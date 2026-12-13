mod archive;
mod macho;
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
    time::SystemTime,
};

fn run(command: &mut Command) -> Result<String> {
    let result = command
        .output()
        .with_context(|| format!("Could not run {:?}", command.get_program()))?;
    ensure!(
        result.status.success(),
        "{:?} failed ({}). {}{}",
        command.get_program(),
        result.status,
        String::from_utf8_lossy(&result.stderr),
        String::from_utf8_lossy(&result.stdout)
    );
    Ok(String::from_utf8_lossy(&result.stdout).trim().to_owned())
}

fn field(plist: &Path, key: &str) -> Result<String> {
    run(Command::new("/usr/bin/plutil")
        .args(["-extract", key, "raw", "-expect", "string", "-o", "-"])
        .arg(plist))
}
fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 200
        && id
            .split('.')
            .all(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-'))
}

#[derive(Serialize, Deserialize, Debug)]
pub struct Game {
    pub id: String,
    pub name: String,
    pub version: String,
    pub path: PathBuf,
}

struct Stage(PathBuf);
impl Drop for Stage {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub fn install(ipa: &Path, library: &Path) -> Result<Game> {
    fs::create_dir_all(library)?;
    let dir = library.join(format!(
        ".import-{}",
        SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)?
            .as_nanos()
    ));
    fs::create_dir(&dir)?;
    let stage = Stage(dir);
    let app = archive::extract(ipa, &stage.0)?;
    let plist = app.join("Info.plist");
    ensure!(
        fs::metadata(&plist)?.len() < 4 * 1024 * 1024,
        "Info.plist too large"
    );
    let id = field(&plist, "CFBundleIdentifier")?;
    ensure!(valid_id(&id), "Invalid bundle identifier");
    let dest = library.join(&id);
    ensure!(
        !dest.try_exists()?,
        "Already installed. Remove the existing copy first."
    );
    let exe = field(&plist, "CFBundleExecutable")?;
    ensure!(
        !matches!(exe.as_str(), "" | "." | "..") && !exe.contains(['/', '\\', '\0']),
        "Invalid executable name"
    );
    let name = field(&plist, "CFBundleDisplayName")
        .or_else(|_| field(&plist, "CFBundleName"))
        .unwrap_or_else(|_| exe.clone());
    let version = field(&plist, "CFBundleShortVersionString").unwrap_or_default();
    let game = Game {
        id,
        name,
        version,
        path: dest.join("Game.app"),
    };
    macho::convert(&app.join(&exe), &stage.0, true).context("Cannot prepare main executable")?;
    if app.join("Frameworks").is_dir() {
        macho::dependencies(&app.join("Frameworks"), &stage.0)?;
    }
    for (key, value) in [
        (
            "CFBundleIdentifier",
            format!("org.openipa.guest.{}", game.id),
        ),
        ("CFBundlePackageType", "APPL".into()),
    ] {
        run(Command::new("/usr/bin/plutil")
            .args(["-replace", key, "-string", &value])
            .arg(&plist))?;
    }
    run(Command::new("/usr/bin/plutil")
        .args([
            "-replace",
            "CFBundleSupportedPlatforms",
            "-json",
            r#"["MacOSX"]"#,
        ])
        .arg(&plist))?;
    let entitlements = stage.0.join("sandbox.plist");
    fs::write(&entitlements, include_bytes!("../native/App.entitlements"))?;
    macho::sign(&app, Some(&entitlements))?;
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(&app))?;
    fs::remove_file(entitlements)?;
    fs::write(stage.0.join("app.json"), serde_json::to_vec_pretty(&game)?)?;
    fs::rename(&stage.0, dest)?;
    Ok(game)
}

pub fn list(library: &Path) -> Result<Vec<Game>> {
    let mut games = vec![];
    if !library.try_exists()? {
        return Ok(games);
    }
    for entry in fs::read_dir(library)? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() || !valid_id(&entry.file_name().to_string_lossy()) {
            continue;
        }
        let metadata = entry.path().join("app.json");
        if !metadata.is_file() {
            continue;
        }
        let mut game: Game = serde_json::from_slice(&fs::read(metadata)?)?;
        ensure!(
            entry.file_name() == game.id.as_str(),
            "Library identifier mismatch"
        );
        game.path = entry.path().join("Game.app");
        games.push(game)
    }
    games.sort_by_cached_key(|g| g.name.to_lowercase());
    Ok(games)
}

pub fn request(action: &str, arg: &str, library: &Path) -> Result<String> {
    match action {
        "import" => Ok(serde_json::to_string(&install(Path::new(arg), library)?)?),
        "list" => Ok(serde_json::to_string(&list(library)?)?),
        "launch" => {
            let game = list(library)?
                .into_iter()
                .find(|g| g.id == arg)
                .context("App not installed")?;
            run(Command::new("/usr/bin/open").arg(game.path))
        }
        _ => bail!("Usage: openipa import FILE.ipa | list | launch BUNDLE_ID"),
    }
}

pub mod input;
use std::ffi::{CStr, CString, c_char};

/// # Safety
/// All inputs must be valid NUL-terminated strings for the duration of this call.
/// The returned buffer belongs to the caller and must be passed to oi_free once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oi_request(
    action: *const c_char,
    arg: *const c_char,
    root: *const c_char,
) -> *mut c_char {
    let result = std::panic::catch_unwind(|| unsafe {
        request(
            CStr::from_ptr(action).to_str()?,
            CStr::from_ptr(arg).to_str()?,
            Path::new(CStr::from_ptr(root).to_str()?),
        )
    });
    let text = match result {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => serde_json::json!({"error":format!("{e:#}")}).to_string(),
        Err(_) => r#"{"error":"Unexpected importer failure"}"#.into(),
    };
    CString::new(text).unwrap_or_default().into_raw()
}

/// # Safety
/// `ptr` must be a live buffer returned by oi_request.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oi_free(ptr: *mut c_char) {
    drop(unsafe { CString::from_raw(ptr) });
}
