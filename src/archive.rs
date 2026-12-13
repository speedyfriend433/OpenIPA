use anyhow::{Context, Result, ensure};
use std::{
    fs::{self, File},
    io::{self, Read},
    path::{Path, PathBuf},
};
use zip::ZipArchive;

const LIMIT: u64 = 32 * 1024 * 1024 * 1024;

fn relative(name: &str) -> Result<Option<&str>> {
    ensure!(
        !name.starts_with('/') && !name.contains(['\\', '\0']) && name.len() <= 4096,
        "Invalid archive path"
    );
    let parts = name.strip_suffix('/').unwrap_or(name);
    ensure!(
        parts.split('/').all(|s| !matches!(s, "" | "." | "..")) && parts.split('/').count() <= 64,
        "Invalid archive path"
    );
    Ok(parts.strip_prefix("Payload/"))
}

pub fn extract(ipa: &Path, stage: &Path) -> Result<PathBuf> {
    let mut archive = ZipArchive::new(File::open(ipa).context("Can't read IPA")?)
        .context("Expected a ZIP-format IPA")?;
    ensure!(archive.len() <= 250_000, "Too many archive entries");
    let mut root = None;
    for i in 0..archive.len() {
        let f = archive.by_index_data(i)?;
        if let Some(path) = relative(&f.name()?)?
            && let Some(dir) = path.strip_suffix("/Info.plist")
            && !dir.contains('/')
            && dir.ends_with(".app")
        {
            ensure!(root.is_none(), "Multiple apps in Payload");
            root = Some(format!("Payload/{dir}/"));
        }
    }
    let prefix = root.context("Missing Payload/<name>.app/Info.plist")?;
    let app = stage.join("Game.app");
    fs::create_dir(&app)?;
    let mut budget = LIMIT;
    for i in 0..archive.len() {
        let mut file = archive.by_index(i)?;
        let filename = file.name()?;
        relative(&filename)?;
        let Some(name) = filename.strip_prefix(&prefix) else {
            continue;
        };
        ensure!(!file.is_symlink(), "Symbolic links are unsupported");
        if name.is_empty()
            || matches!(
                name.split('/').next(),
                Some(
                    "PlugIns"
                        | "Watch"
                        | "AppClips"
                        | "_CodeSignature"
                        | "embedded.mobileprovision"
                )
            )
        {
            continue;
        }
        let out = app.join(name);
        if file.is_dir() {
            fs::create_dir_all(out)?;
            continue;
        }
        let size = file.size();
        budget = budget
            .checked_sub(size)
            .context("App exceeds 32 GiB unpacked")?;
        fs::create_dir_all(out.parent().unwrap())?;
        let mut dest = File::create_new(&out).context("Duplicate or invalid filename in IPA")?;
        ensure!(
            io::copy(&mut file.by_ref().take(size + 1), &mut dest)? == size,
            "Incorrect entry size"
        );
    }
    Ok(app)
}

#[test]
fn archive_paths() {
    for bad in [
        "../bad",
        "/x",
        "Payload//x",
        "Payload/App.app/../bad",
        "Payload/a\\b",
    ] {
        assert!(relative(bad).is_err());
    }
    assert_eq!(
        relative("Payload/App.app/a b").unwrap(),
        Some("App.app/a b")
    );
}
