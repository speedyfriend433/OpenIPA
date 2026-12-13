//! Prepare a separate Mac Catalyst project for an authorized local build.
//! Xcode owns provisioning and signing. Never import an app's entitlements.
use super::{LAYOUT, Stage, field, list, run, valid_id};
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

fn check_tree(dir: &Path) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let kind = entry.file_type()?;
        ensure!(
            kind.is_dir() || kind.is_file(),
            "Unsupported link or special file in app"
        );
        if kind.is_dir() {
            check_tree(&entry.path())?;
        }
    }
    Ok(())
}

fn file_name(file: &Path) -> Result<&str> {
    let name = file
        .file_name()
        .and_then(|n| n.to_str())
        .context("Invalid filename")?;
    ensure!(
        name.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b" ._-+".contains(&b))
            && !name.starts_with('.'),
        "Unsupported code filename: {name}"
    );
    Ok(name)
}

fn write_plist(file: &Path, value: &Value) -> Result<()> {
    fs::write(file, serde_json::to_vec(value)?)?;
    run(Command::new("/usr/bin/plutil")
        .args(["-convert", "xml1"])
        .arg(file))?;
    Ok(())
}

fn copy_phase(
    objects: &mut Value,
    destination: u32,
    subpath: &str,
    sources: &[(&str, bool)],
) -> String {
    let mut files = Vec::new();
    for &(path, sign) in sources {
        let id = format!("{:024X}", objects.as_object().unwrap().len() + 0x100);
        let kind = if path.ends_with(".framework") {
            "wrapper.framework"
        } else if path.ends_with(".dylib") {
            "compiled.mach-o.dylib"
        } else if path.ends_with("/Resources") {
            "folder"
        } else {
            "compiled.mach-o.executable"
        };
        objects[&id] = json!({"isa":"PBXFileReference","explicitFileType":kind,"path":path,"sourceTree":"SOURCE_ROOT"});
        let build = format!("{:024X}", objects.as_object().unwrap().len() + 0x100);
        objects[&build] = json!({"isa":"PBXBuildFile","fileRef":id});
        if sign {
            objects[&build]["settings"] = json!({"ATTRIBUTES":["CodeSignOnCopy"]});
        }
        files.push(build);
    }
    let phase = format!("{:024X}", objects.as_object().unwrap().len() + 0x100);
    objects[&phase] = json!({"isa":"PBXCopyFilesBuildPhase","buildActionMask":2147483647,"dstSubfolderSpec":destination,"dstPath":subpath,"files":files,"runOnlyForDeploymentPostprocessing":0});
    phase
}

fn project(dir: &Path, exe: &str, id: &str) -> Result<()> {
    let mut spec: Value = serde_json::from_str(include_str!("project.json"))?;
    let objects = &mut spec["objects"];
    let bin = format!("Payload/{exe}");
    // Xcode copy destinations 6 and 1 are the executable directory and wrapper.
    let mut phases = vec![copy_phase(objects, 6, "", &[(&bin, false)])];
    let payload = dir.join("Payload");
    for (folder, destination, subpath) in [("Libraries", 6, ""), ("Frameworks", 6, "Frameworks")] {
        if payload.join(folder).is_dir() {
            let mut paths = vec![];
            for entry in fs::read_dir(payload.join(folder))? {
                let path = entry?.path();
                let name = file_name(&path)?;
                ensure!(
                    (path.is_file() && name.ends_with(".dylib"))
                        || (path.is_dir() && name.ends_with(".framework")),
                    "Unsupported embedded code: {name}"
                );
                paths.push(format!("Payload/{folder}/{name}"));
            }
            paths.sort();
            let sources: Vec<_> = paths.iter().map(|p| (p.as_str(), true)).collect();
            phases.push(copy_phase(objects, destination, subpath, &sources));
        }
    }
    phases.push(copy_phase(
        objects,
        1,
        "Contents",
        &[("Payload/Resources", false)],
    ));
    objects["A00000000000000000000005"]["buildPhases"] = json!(phases);
    for config in ["A0000000000000000000000C", "A0000000000000000000000D"] {
        let settings = &mut objects[config]["buildSettings"];
        settings["PRODUCT_BUNDLE_IDENTIFIER"] = json!(id);
        settings["EXECUTABLE_NAME"] = json!(exe);
    }
    let project = dir.join("OpenIPAGuest.xcodeproj");
    fs::create_dir(&project)?;
    write_plist(&project.join("project.pbxproj"), &spec)
}

pub fn export(library: &Path, id: &str, parent: &Path) -> Result<PathBuf> {
    ensure!(valid_id(id), "Invalid bundle ID");
    let game = list(library)?
        .into_iter()
        .find(|g| g.id == id)
        .context("App not installed")?;
    ensure!(
        game.layout == LAYOUT,
        "Update the OpenIPA copy before exporting"
    );
    let source = game.path;
    ensure!(source.symlink_metadata()?.is_dir(), "Invalid installation");
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--strict", "--deep"])
        .arg(&source))?;
    let uuid = run(&mut Command::new("/usr/bin/uuidgen"))?.to_ascii_lowercase();
    let new_id = format!("org.openipa.local.guest-{uuid}");
    fs::create_dir_all(parent)?;
    let parent = parent.canonicalize()?;
    ensure!(
        !parent.starts_with(library.canonicalize()?),
        "Choose a directory outside the app library"
    );
    let destination = parent.join(format!("{id}-{uuid}"));
    let dir = parent.join(format!(".export-{uuid}"));
    fs::create_dir(&dir)?;
    let stage = Stage(dir);
    fs::write(stage.0.join(".gitignore"), "*\n")?;
    let input = stage.0.join("App");
    let payload = stage.0.join("Payload");
    fs::create_dir(&payload)?;
    run(Command::new("/bin/cp").arg("-cR").arg(&source).arg(&input))?;
    check_tree(&input)?;
    let info = input.join("Info.plist");
    let exe = field(&info, "CFBundleExecutable")?;
    ensure!(
        file_name(Path::new(&exe))? == exe
            && input.join(&exe).is_file()
            && !matches!(
                exe.as_str(),
                "Libraries" | "Resources" | "Frameworks" | "Info.plist" | "PkgInfo"
            ),
        "Invalid executable"
    );
    let resources = payload.join("Resources");
    fs::create_dir(&resources)?;
    let libs = payload.join("Libraries");
    // Enumerate before moving entries so filesystem iteration remains stable.
    let entries = fs::read_dir(&input)?.collect::<std::io::Result<Vec<_>>>()?;
    for entry in entries {
        let file = entry.path();
        let name = entry.file_name();
        if file == info
            || name == "_CodeSignature"
            || name == "PkgInfo"
            || name == "embedded.mobileprovision"
            || name == "embedded.provisionprofile"
        {
            continue;
        }
        if name == "Frameworks" || file == input.join(&exe) {
            fs::rename(&file, payload.join(name))?;
        } else if file.extension().is_some_and(|s| s == "dylib") {
            fs::create_dir_all(&libs)?;
            fs::rename(&file, libs.join(name))?;
        } else {
            fs::rename(&file, resources.join(name))?;
        }
    }
    // Xcode expands expressions in its input plist. Allow only the generated
    // bundle ID setting, never expressions supplied in an imported build.
    let xml = run(Command::new("/usr/bin/plutil")
        .args(["-convert", "xml1", "-o", "-"])
        .arg(&info))?;
    ensure!(
        !xml.contains("$(") && !xml.contains("${"),
        "Unexpected build setting in imported Info.plist"
    );
    run(Command::new("/usr/bin/plutil")
        .args([
            "-replace",
            "CFBundleIdentifier",
            "-string",
            "$(PRODUCT_BUNDLE_IDENTIFIER)",
        ])
        .arg(&info))?;
    for key in [
        "UIDeviceFamily",
        "LSRequiresIPhoneOS",
        "MinimumOSVersion",
        "DTPlatformName",
        "DTSDKName",
        "CFBundleURLTypes",
        "CFBundleDocumentTypes",
        "LSEnvironment",
    ] {
        if Command::new("/usr/bin/plutil")
            .args(["-type", key])
            .arg(&info)
            .output()?
            .status
            .success()
        {
            run(Command::new("/usr/bin/plutil")
                .args(["-remove", key])
                .arg(&info))?;
        }
    }
    fs::rename(info, stage.0.join("Guest.plist"))?;
    fs::write(
        stage.0.join("Guest.entitlements"),
        include_str!("guest.entitlements"),
    )?;
    project(&stage.0, &exe, &new_id)?;
    fs::remove_dir_all(input)?;
    fs::rename(&stage.0, &destination)?;
    Ok(destination.join("OpenIPAGuest.xcodeproj"))
}
