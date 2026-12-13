mod archive;
mod catalyst;
mod diagnostics;
mod libraries;
mod macho;
mod playcover;
mod project;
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
    #[serde(default)]
    layout: u32,
}

const LAYOUT: u32 = 2;

#[unsafe(no_mangle)]
pub extern "C" fn oi_layout_version() -> u32 {
    LAYOUT
}

struct Stage(PathBuf);
impl Drop for Stage {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn seal(app: &Path, stage: &Stage) -> Result<()> {
    let entitlements = stage.0.join("sandbox.plist");
    fs::write(&entitlements, include_bytes!("../native/App.entitlements"))?;
    macho::sign(app, Some(&entitlements))?;
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(app))?;
    fs::remove_file(entitlements)?;
    Ok(())
}

fn staging(library: &Path) -> Result<Stage> {
    let dir = library.join(format!(
        ".import-{}",
        SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)?
            .as_nanos()
    ));
    fs::create_dir(&dir)?;
    Ok(Stage(dir))
}

// Keep the old prefix namespace disjoint from new suffixed identifiers.
fn supports_suffix(id: &str) -> bool {
    !id.to_ascii_lowercase().starts_with("org.openipa.guest.")
}

fn guest_id(id: &str, suffix: bool) -> String {
    if suffix {
        format!("{id}.openipa.guest")
    } else {
        format!("org.openipa.guest.{id}")
    }
}

pub fn install(ipa: &Path, library: &Path) -> Result<Game> {
    fs::create_dir_all(library)?;
    let stage = staging(library)?;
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
        layout: LAYOUT,
    };
    macho::convert(&app.join(&exe), &stage.0, true).context("Cannot prepare main executable")?;
    if app.join("Frameworks").is_dir() {
        macho::dependencies(&app.join("Frameworks"), &stage.0)?;
    }
    macho::adapt_loose(&app, &stage.0)?;
    for (key, value) in [
        (
            "CFBundleIdentifier",
            guest_id(&game.id, supports_suffix(&game.id)),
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
    seal(&app, &stage)?;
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

// Upgrade older installations on Play. Only swap the app once the
// staged copy has been converted, signed and verified. Keep all user data
// and sibling files in place. An interrupted metadata write is retryable.
fn prepare(library: &Path, id: &str) -> Result<Game> {
    prepare_as(library, id, None)
}

// Only change an existing identifier by explicit request. Keep the library key and control layout
// stable. Info.plist in the signed bundle is the only source of the live ID.
fn prepare_as(library: &Path, id: &str, suffix: Option<bool>) -> Result<Game> {
    let mut game = list(library)?
        .into_iter()
        .find(|g| g.id == id)
        .context("App not installed")?;
    if game.layout >= LAYOUT && suffix.is_none() {
        return Ok(game);
    }
    let app = &game.path;
    ensure!(
        app.symlink_metadata()?.is_dir(),
        "Expected an app directory"
    );
    let mut new_id = None;
    if let Some(suffix) = suffix {
        ensure!(
            !suffix || supports_suffix(id),
            "Reserved OpenIPA identifier"
        );
        let requested = guest_id(id, suffix);
        let plist = app.join("Info.plist");
        ensure!(plist.symlink_metadata()?.is_file(), "Invalid Info.plist");
        if field(&plist, "CFBundleIdentifier")? != requested {
            new_id = Some(requested);
        } else if game.layout >= LAYOUT {
            return Ok(game);
        }
    }
    let stage = staging(library)?;
    let dir = app.parent().context("Missing library entry")?;
    let exe = field(&app.join("Info.plist"), "CFBundleExecutable")?;
    ensure!(
        !exe.contains(['/', '\\', '\0']) && !matches!(exe.as_str(), "" | "." | ".."),
        "Invalid executable"
    );
    ensure!(
        app.join(&exe).symlink_metadata()?.is_file(),
        "Missing executable"
    );
    let marketplace = macho::needs_marketplace(&app.join(&exe))?;
    let loose = game.layout < 1 && !macho::loose_libraries(app)?.is_empty();
    game.layout = game.layout.max(LAYOUT);
    let metadata = stage.0.join("app.json");
    fs::write(&metadata, serde_json::to_vec_pretty(&game)?)?;
    if loose || marketplace || new_id.is_some() {
        run(Command::new("/usr/bin/codesign")
            .args(["--verify", "--deep", "--strict"])
            .arg(app))?;
        let copy = stage.0.join("Game.app");
        run(Command::new("/bin/cp").arg("-cR").arg(app).arg(&copy))?;
        if loose {
            macho::adapt_loose(&copy, &stage.0)?;
        }
        if marketplace {
            macho::adapt_marketplace(&copy.join(&exe))?;
        }
        if let Some(name) = new_id {
            run(Command::new("/usr/bin/plutil")
                .args(["-replace", "CFBundleIdentifier", "-string", &name])
                .arg(copy.join("Info.plist")))?;
        }
        seal(&copy, &stage)?;
        let src = CString::new(copy.as_os_str().as_encoded_bytes())?;
        let dst = CString::new(app.as_os_str().as_encoded_bytes())?;
        // SAFETY: both paths are distinct NUL-terminated names alive through the call.
        if unsafe { libc::renamex_np(src.as_ptr(), dst.as_ptr(), libc::RENAME_SWAP) } != 0 {
            return Err(std::io::Error::last_os_error()).context("Could not replace app");
        }
    }
    fs::rename(metadata, dir.join("app.json"))?;
    Ok(game)
}

pub fn request(action: &str, arg: &str, library: &Path) -> Result<String> {
    match action {
        "export-project" => {
            let parent = std::env::var_os("OPENIPA_PROJECTS")
                .map(PathBuf::from)
                .unwrap_or_else(|| library.with_file_name("DeveloperBuilds"));
            Ok(serde_json::to_string(&project::export(
                library, arg, &parent,
            )?)?)
        }
        "catalyst-build" => Ok(serde_json::to_string(&catalyst::inspect(Path::new(arg))?)?),
        "import" => Ok(serde_json::to_string(&install(Path::new(arg), library)?)?),
        "list" => Ok(serde_json::to_string(&list(library)?)?),
        "playcover-path" => Ok(serde_json::to_string(&playcover::verified_copy(
            library, arg,
        )?)?),
        "libraries" => Ok(serde_json::to_string(&libraries::report(library, arg)?)?),
        "diagnose" => diagnostics::launch(library, arg),
        "suffix-id" | "prefix-id" => Ok(serde_json::to_string(&prepare_as(
            library,
            arg,
            Some(action == "suffix-id"),
        )?)?),
        "prepare" => Ok(serde_json::to_string(&prepare(library, arg)?)?),
        "launch" => {
            let game = prepare(library, arg)?;
            run(Command::new("/usr/bin/open").arg(game.path))
        }
        _ => bail!(
            "Usage: openipa import FILE.ipa | list | export-project BUNDLE_ID | catalyst-build FILE.app | playcover-path BUNDLE_ID | libraries BUNDLE_ID | prepare BUNDLE_ID | suffix-id BUNDLE_ID | prefix-id BUNDLE_ID | diagnose BUNDLE_ID | launch BUNDLE_ID"
        ),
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
