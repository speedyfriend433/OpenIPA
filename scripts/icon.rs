// Package standard and Retina PNG representations in a macOS icon family.
use std::{env, fs, io, path::Path, process::Command};

fn chunk(out: &mut Vec<u8>, tag: &[u8; 4], data: &[u8]) {
    out.extend(tag);
    out.extend(((data.len() + 8) as u32).to_be_bytes());
    out.extend(data);
}

fn main() -> io::Result<()> {
    let input = Path::new("assets/OpenIPA.png");
    let dir = env::args_os().nth(1).expect("output directory");
    let tmp = Path::new(&dir).join("scaled.png");
    let mut images = Vec::new();
    for (pixels, standard, retina) in [
        (16, Some(b"icp4"), None),
        (32, Some(b"icp5"), Some(b"ic11")),
        (64, Some(b"icp6"), Some(b"ic12")),
        (128, Some(b"ic07"), None),
        (256, Some(b"ic08"), Some(b"ic13")),
        (512, Some(b"ic09"), Some(b"ic14")),
        (1024, None, Some(b"ic10")),
    ] {
        let png = if pixels == 1024 {
            fs::read(input)?
        } else {
            let side = pixels.to_string();
            let status = Command::new("/usr/bin/sips")
                .args(["-z", &side, &side])
                .arg(input)
                .arg("--out")
                .arg(&tmp)
                .stdout(std::process::Stdio::null())
                .status()?;
            if !status.success() {
                return Err(io::Error::other("Cannot scale app icon"));
            }
            fs::read(&tmp)?
        };
        for tag in [standard, retina].into_iter().flatten() {
            chunk(&mut images, tag, &png);
        }
    }
    let mut icon = Vec::new();
    chunk(&mut icon, b"icns", &images);
    fs::write(Path::new(&dir).join("OpenIPA.icns"), icon)
}
