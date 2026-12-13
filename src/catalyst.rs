//! Read-only validation for a developer's existing Xcode product. No private
//! signing identity or provisioning data is read into the launcher.
use super::{field, run, valid_id};
use anyhow::{Context, Result, ensure};
use serde::Serialize;
use std::{
    path::{Path, PathBuf},
    process::Command,
};

#[derive(Serialize)]
pub struct CatalystBuild {
    path: PathBuf,
    identifier: String,
    name: String,
    version: String,
    team: String,
}

fn signing_team(details: &str) -> Result<&str> {
    details.lines().find_map(|line| line.strip_prefix("TeamIdentifier="))
        .filter(|s| s.len() == 10 && s.bytes().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit()))
        .context("No signing team found. In Xcode, select your Apple development team and rebuild for My Mac (Mac Catalyst).")
}

pub fn inspect(path: &Path) -> Result<CatalystBuild> {
    let path = path
        .canonicalize()
        .context("Cannot find the linked .app. Link the new build if it moved.")?;
    ensure!(
        path.extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("app")),
        "Select a Mac Catalyst .app"
    );
    let contents = path.join("Contents");
    let plist = contents.join("Info.plist");
    ensure!(
        contents.symlink_metadata().is_ok_and(|m| m.is_dir())
            && plist
                .symlink_metadata()
                .is_ok_and(|m| m.is_file() && m.len() < 4 * 1024 * 1024),
        "Choose a Mac Catalyst build with Contents/Info.plist"
    );
    let identifier = field(&plist, "CFBundleIdentifier")?;
    ensure!(
        valid_id(&identifier) && field(&plist, "CFBundlePackageType")? == "APPL",
        "Invalid application identifier or package type"
    );
    let executable = field(&plist, "CFBundleExecutable")?;
    ensure!(
        !matches!(executable.as_str(), "" | "." | "..") && !executable.contains(['/', '\\', '\0']),
        "Invalid executable name"
    );
    let bin = contents.join("MacOS").join(&executable);
    ensure!(
        contents.join("MacOS").symlink_metadata()?.is_dir() && bin.symlink_metadata()?.is_file(),
        "Expected a regular app executable"
    );
    let platforms = run(Command::new("/usr/bin/xcrun")
        .args(["vtool", "-arch", "arm64", "-show-build"])
        .arg(bin))?;
    ensure!(
        platforms
            .lines()
            .any(|line| line.trim() == "platform MACCATALYST"),
        "Build for My Mac (Mac Catalyst) on Apple silicon"
    );
    let details = Command::new("/usr/bin/codesign")
        .args(["--display", "--verbose=2"])
        .arg(&path)
        .output()?;
    let text = String::from_utf8_lossy(&details.stderr);
    let team = signing_team(&text)?.to_owned();
    ensure!(
        contents
            .join("embedded.provisionprofile")
            .symlink_metadata()
            .is_ok_and(|m| m.is_file()),
        "Missing Mac provisioning profile. Enable automatic signing for your team in Xcode."
    );
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(&path))
    .context("The Catalyst build failed signature verification")?;
    // Only the outer bundle should match this identifier. Frameworks can
    // have their own identifiers. The OS enforces provisioning at launch.
    let verify_requirement = |requirement: &str| {
        run(Command::new("/usr/bin/codesign")
            .args(["--verify", "--strict", "--test-requirement", requirement])
            .arg(&path))
    };
    verify_requirement(&format!(
        r#"=anchor apple generic and identifier "{identifier}" and certificate leaf[subject.OU] = "{team}""#
    ))
    .context("Check that the Apple signing identity matches this team and bundle ID in Xcode")?;
    // A copied executable can target Catalyst even when Xcode signed the
    // wrapper for plain macOS. Check the wrapper separately from the binary.
    verify_requirement(
        r#"=entitlement["com.apple.application-identifier"] exists and entitlement["application-identifier"] exists"#,
    )
    .context("Missing Mac Catalyst app ID entitlements. Build for My Mac (Mac Catalyst) in Xcode and link the .app from Debug-maccatalyst. For older OpenIPA projects, remove the Supported Platforms override in Build Settings first")?;
    let name = field(&plist, "CFBundleDisplayName")
        .or_else(|_| field(&plist, "CFBundleName"))
        .unwrap_or(executable);
    let version = field(&plist, "CFBundleShortVersionString").unwrap_or_default();
    Ok(CatalystBuild {
        path,
        identifier,
        team,
        name,
        version,
    })
}

#[test]
fn distinguishes_team_signatures_from_local_builds() {
    assert_eq!(
        signing_team("Identifier=sample\nTeamIdentifier=AB12CDE345\n").unwrap(),
        "AB12CDE345"
    );
    for line in [
        "TeamIdentifier=not set",
        "Signature=adhoc",
        "TeamIdentifier=ZZZZZZZZZZ extra",
    ] {
        assert!(signing_team(line).is_err());
    }
}
