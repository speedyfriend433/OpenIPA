//! Inspect the existing import without loading or modifying any game code.
use crate::{field, list, run};
use anyhow::{Context, Result, ensure};
use std::{collections::BTreeSet, fs, path::Path, process::Command};

fn scan(root: &Path, dir: &Path, files: &mut BTreeSet<String>) -> Result<()> {
    ensure!(
        dir.strip_prefix(root)?.components().count() <= 64,
        "Bundle is too deeply nested"
    );
    for item in fs::read_dir(dir)? {
        let item = item?;
        let path = item.path();
        let ty = item.file_type()?;
        if ty.is_dir() {
            scan(root, &path, files)?;
        } else if ty.is_file()
            && (path
                .extension()
                .is_some_and(|ext| ext.eq_ignore_ascii_case("dylib"))
                || (dir.extension().is_some_and(|s| s == "framework")
                    && dir.file_stem() == path.file_name()))
        {
            files.insert(path.strip_prefix(root)?.to_string_lossy().into_owned());
        }
    }
    Ok(())
}

fn describe(files: &BTreeSet<String>, output: &str) -> String {
    let mut entries = files.clone();
    let mut report = Vec::new();
    for line in output.lines().skip(1) {
        let Some((name, detail)) = line.trim().split_once(" (compatibility version ") else {
            continue;
        };
        let Some((prefix, suffix)) = name.split_once('/') else {
            continue;
        };
        if !matches!(prefix, "@executable_path" | "@loader_path" | "@rpath") {
            continue;
        }
        let relative = suffix.strip_prefix("./").unwrap_or(suffix);
        let framework = format!("Frameworks/{relative}");
        let kind = if detail.contains(", weak)") {
            "Optional"
        } else {
            "Required"
        };
        let candidate = if prefix == "@rpath" && files.contains(&framework) {
            &framework
        } else {
            relative
        };
        let found = files.contains(candidate);
        entries.remove(candidate);
        let state = if found {
            "present"
        } else if prefix == "@rpath" {
            "not found at common bundle paths"
        } else {
            "missing"
        };
        report.push(format!("{kind} · {state}\n{name}"));
    }
    for path in entries {
        report.push(format!("Bundled · no direct executable reference\n{path}"));
    }
    if report.is_empty() {
        "No local library references or bundled dynamic libraries.".into()
    } else {
        report.join("\n\n")
    }
}

pub fn report(root: &Path, id: &str) -> Result<String> {
    let app = list(root)?
        .into_iter()
        .find(|g| g.id == id)
        .context("App not installed")?
        .path;
    ensure!(app.symlink_metadata()?.is_dir(), "Invalid app");
    let name = field(&app.join("Info.plist"), "CFBundleExecutable")?;
    ensure!(
        !name.contains(['/', '\\', '\0']) && !matches!(name.as_str(), "" | "." | ".."),
        "Invalid executable"
    );
    let exe = app.join(name);
    ensure!(exe.symlink_metadata()?.is_file(), "Missing executable");
    let output = run(Command::new("/usr/bin/otool").arg("-L").arg(exe))?;
    let mut files = BTreeSet::new();
    scan(&app, &app, &mut files)?;
    Ok(describe(&files, &output))
}

#[test]
fn distinguishes_optional_and_transitive_libraries() {
    let files = BTreeSet::from(["Feature.dylib".into(), "Assets/Other.dylib".into()]);
    let out = describe(
        &files,
        "Example:\n @executable_path/Feature.dylib (compatibility version 1, current version 1)\n @executable_path/Extra.dylib (compatibility version 0, current version 0, weak)",
    );
    assert!(out.contains("Required · present"));
    assert!(out.contains("Optional · missing"));
    assert!(out.contains("no direct executable reference\nAssets/Other.dylib"));
}
