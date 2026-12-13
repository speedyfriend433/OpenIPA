use crate::run;
use anyhow::{Context, Result, bail, ensure};
use std::{
    fs::{self, File, Permissions},
    io::{BufReader, Read},
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::Command,
};

fn u32_at(buf: &[u8], offset: usize) -> Result<u32> {
    Ok(u32::from_le_bytes(
        buf.get(offset..offset + 4)
            .context("Truncated Mach-O")?
            .try_into()?,
    ))
}

// The iOS install name has no alias in some Catalyst shared caches.
// Keep the import weak and use Apple's own versioned system framework.
const MARKETPLACE_IOS: &str = "/System/Library/Frameworks/MarketplaceKit.framework/MarketplaceKit";
const MARKETPLACE_MAC: &str = "/System/iOSSupport/System/Library/Frameworks/MarketplaceKit.framework/Versions/A/MarketplaceKit";

fn weak_marketplace(cmd: &[u8]) -> Result<bool> {
    let offset = u32_at(cmd, 8)? as usize;
    ensure!(
        offset >= 24 && offset < cmd.len(),
        "Invalid weak library name offset"
    );
    let name = std::ffi::CStr::from_bytes_until_nul(&cmd[offset..])
        .context("Missing library name terminator")?;
    Ok(name.to_bytes() == MARKETPLACE_IOS.as_bytes())
}

pub fn adapt_marketplace(path: &Path) -> Result<()> {
    run(Command::new("/usr/bin/install_name_tool")
        .args(["-change", MARKETPLACE_IOS, MARKETPLACE_MAC])
        .arg(path))
    .context("Cannot resolve the MarketplaceKit system library")?;
    Ok(())
}

pub fn needs_marketplace(path: &Path) -> Result<bool> {
    let mut file = File::open(path)?;
    let mut header = [0; 32];
    file.read_exact(&mut header)?;
    ensure!(
        u32_at(&header, 0)? == 0xfeedfacf,
        "Invalid installed executable"
    );
    Ok(read_target(&header, &mut file)?.marketplace)
}

fn read_target(header: &[u8], file: &mut impl Read) -> Result<Target> {
    let size = u32_at(header, 20)? as usize;
    ensure!(size <= 16 * 1024 * 1024, "Oversized load commands");
    let mut buf = vec![0; size];
    file.read_exact(&mut buf)?;
    commands(&buf, u32_at(header, 16)?)
}

#[derive(Debug, PartialEq)]
struct Target {
    catalyst: bool,
    marketplace: bool,
    min: u32,
    sdk: u32,
}

fn commands(mut buf: &[u8], count: u32) -> Result<Target> {
    let mut version = None;
    let mut marketplace = false;
    for _ in 0..count {
        let kind = u32_at(buf, 0)?;
        let n = u32_at(buf, 4)? as usize;
        ensure!((8..=buf.len()).contains(&n), "Invalid Mach-O command");
        let (cmd, next) = buf.split_at(n);
        match kind {
            0x80000018 => marketplace |= weak_marketplace(cmd)?,
            0x2c | 0x21 => ensure!(
                u32_at(cmd, 16)? == 0,
                "Encrypted executable. Export an unencrypted build from the developer."
            ),
            0x32 => {
                let platform = u32_at(cmd, 8)?;
                ensure!(matches!(platform, 2 | 6), "Expected an iOS device binary");
                version = Some(Target {
                    marketplace: false,
                    catalyst: platform == 6,
                    min: u32_at(cmd, 12)?,
                    sdk: u32_at(cmd, 16)?,
                });
            }
            0x25 => {
                version = Some(Target {
                    marketplace: false,
                    catalyst: false,
                    min: u32_at(cmd, 8)?,
                    sdk: u32_at(cmd, 12)?,
                })
            }
            _ => (),
        }
        buf = next;
    }
    let mut target = version.context("Missing iOS deployment target")?;
    target.marketplace = marketplace;
    Ok(target)
}

fn version(v: u32) -> String {
    format!("{}.{}.{}", v >> 16, v >> 8 & 255, v & 255)
}

pub fn convert(path: &Path, stage: &Path, main: bool) -> Result<()> {
    let mut file = BufReader::new(File::open(path)?);
    let mut header = [0; 32];
    file.read_exact(&mut header)?;
    if matches!(&header[..4], [0xca, 0xfe, 0xba, 0xbe | 0xbf]) {
        let slice = stage.join("slice");
        run(Command::new("/usr/bin/lipo")
            .arg(path)
            .args(["-thin", "arm64", "-output"])
            .arg(&slice))?;
        fs::rename(slice, path)?;
        file = BufReader::new(File::open(path)?);
        file.read_exact(&mut header)?;
    }
    ensure!(
        u32_at(&header, 0)? == 0xfeedfacf && u32_at(&header, 4)? == 0x0100000c,
        "Expected arm64 Mach-O"
    );
    if main {
        ensure!(u32_at(&header, 12)? == 2, "Expected an executable")
    }
    let target = read_target(&header, &mut file)?;
    if target.catalyst {
        ensure!(!main, "Expected an iOS device executable");
        fs::set_permissions(path, Permissions::from_mode(0o755))?;
        if target.marketplace {
            adapt_marketplace(path)?;
        }
        return Ok(());
    }
    let min = target.min.max(13 << 16);
    let output = stage.join("converted");
    run(Command::new("/usr/bin/vtool")
        .args([
            "-arch",
            "arm64",
            "-set-build-version",
            "maccatalyst",
            &version(min),
            &version(target.sdk.max(min)),
            "-replace",
            "-output",
        ])
        .arg(&output)
        .arg(path))?;
    fs::set_permissions(&output, Permissions::from_mode(0o755))?;
    if target.marketplace {
        adapt_marketplace(&output)?;
    }
    fs::rename(output, path)?;
    Ok(())
}

pub fn dependencies(dir: &Path, stage: &Path) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if path.is_dir() {
            dependencies(&path, stage)?;
            if path.extension().is_some_and(|s| s == "framework") {
                sign(&path, None)?;
            }
        } else {
            let mut magic = [0; 4];
            if File::open(&path)?.read_exact(&mut magic).is_err() {
                continue;
            }
            match magic {
                [0xcf, 0xfa, 0xed, 0xfe] | [0xca, 0xfe, 0xba, 0xbe | 0xbf] => {
                    convert(&path, stage, false)
                        .with_context(|| format!("Cannot prepare {}", path.display()))?;
                    sign(&path, None)?;
                }
                _ if path.extension().is_some_and(|s| s == "dylib") => {
                    bail!("Unsupported framework binary")
                }
                _ => (),
            }
        }
    }
    Ok(())
}

pub fn sign(path: &Path, entitlements: Option<&Path>) -> Result<()> {
    let mut cmd = Command::new("/usr/bin/codesign");
    cmd.args(["--force", "--sign", "-", "--timestamp=none"]);
    if let Some(file) = entitlements {
        cmd.arg("--entitlements").arg(file);
    }
    run(cmd.arg(path))?;
    Ok(())
}

#[test]
fn validates_all_load_commands() {
    let words = [0x32_u32, 24, 2, 16 << 16, 17 << 16, 0, 0x2c, 24, 0, 0, 1, 0];
    let mut data: Vec<_> = words.into_iter().flat_map(u32::to_le_bytes).collect();
    assert!(
        commands(&data, 2)
            .unwrap_err()
            .to_string()
            .contains("Encrypted")
    );
    data[40] = 0;
    assert_eq!(
        commands(&data, 2).unwrap(),
        Target {
            marketplace: false,
            catalyst: false,
            min: 16 << 16,
            sdk: 17 << 16
        }
    );
    data[8] = 7;
    assert!(commands(&data, 2).is_err());
    for n in 0..data.len() {
        assert!(commands(&data[..n], 2).is_err());
    }
}

// iOS loaders can resolve @executable_path libraries anywhere in the app.
// The Frameworks subtree is handled separately, including extensionless binaries.
pub fn loose_libraries(app: &Path) -> Result<Vec<PathBuf>> {
    fn scan(dir: &Path, root: bool, paths: &mut Vec<PathBuf>) -> Result<()> {
        for item in fs::read_dir(dir)? {
            let item = item?;
            let ty = item.file_type()?;
            ensure!(!ty.is_symlink(), "Unexpected link in installed app");
            if ty.is_dir() {
                if !(root && item.file_name() == "Frameworks") {
                    scan(&item.path(), false, paths)?;
                }
            } else if ty.is_file()
                && item
                    .path()
                    .extension()
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("dylib"))
            {
                paths.push(item.path());
            }
        }
        Ok(())
    }
    let mut paths = Vec::new();
    scan(app, true, &mut paths)?;
    Ok(paths)
}

pub fn adapt_loose(app: &Path, stage: &Path) -> Result<()> {
    for path in loose_libraries(app)? {
        convert(&path, stage, false).with_context(|| format!("Cannot adapt {}", path.display()))?;
        sign(&path, None)?;
    }
    Ok(())
}

#[test]
fn exact_weak_framework_match() {
    let mut cmd = vec![0; 24];
    cmd[8] = 24;
    cmd.extend_from_slice(MARKETPLACE_IOS.as_bytes());
    assert!(weak_marketplace(&cmd).is_err());
    cmd.push(0);
    assert!(weak_marketplace(&cmd).unwrap());
    cmd[24] = b'@';
    assert!(!weak_marketplace(&cmd).unwrap());
    cmd[8] = 255;
    assert!(weak_marketplace(&cmd).is_err());
}
