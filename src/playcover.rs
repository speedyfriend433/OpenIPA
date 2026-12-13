//! Resolve an existing installation. This path is never an OpenIPA library
//! entry and must never be passed to import, repair, signing or removal.
use super::{field, list, run, valid_id};
use anyhow::{Context, Result, ensure};
use std::{env, path::Path, path::PathBuf, process::Command};

pub fn verified_copy(library: &Path, id: &str) -> Result<PathBuf> {
    ensure!(valid_id(id), "Invalid bundle identifier");
    ensure!(
        list(library)?.iter().any(|game| game.id == id),
        "App not installed in OpenIPA"
    );
    let home = PathBuf::from(env::var_os("HOME").context("Missing home directory")?);
    ensure!(home.is_absolute(), "Invalid home directory");
    let mut app = home.canonicalize()?;
    for dir in [
        "Library",
        "Containers",
        "io.playcover.PlayCover",
        "Applications",
        &format!("{id}.app"),
    ] {
        app.push(dir);
        ensure!(
            app.symlink_metadata().is_ok_and(|m| m.is_dir()),
            "No matching PlayCover installation was found for {id}."
        );
    }

    let plist = app.join("Info.plist");
    let metadata = plist.symlink_metadata()?;
    ensure!(
        metadata.is_file() && metadata.len() < 4 * 1024 * 1024,
        "Invalid PlayCover Info.plist"
    );
    ensure!(
        field(&plist, "CFBundleIdentifier")? == id,
        "PlayCover bundle identifier mismatch"
    );
    ensure!(
        field(&plist, "CFBundlePackageType")? == "APPL",
        "Expected an application bundle"
    );
    let name = field(&plist, "CFBundleExecutable")?;
    ensure!(
        !matches!(name.as_str(), "" | "." | "..") && !name.contains(['/', '\\', '\0']),
        "Invalid executable name"
    );
    ensure!(
        app.join(name).symlink_metadata()?.is_file(),
        "Invalid PlayCover executable"
    );
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(&app))
    .context("The PlayCover copy did not pass signature verification")?;
    Ok(app)
}
