//! User-initiated diagnostic run. Keep only a bounded tail of standard
//! error in memory. Never export application output or attach to processes.
use super::{field, prepare};
use anyhow::{Context, Result, ensure};
use std::{
    collections::VecDeque,
    io::Read,
    os::unix::process::ExitStatusExt,
    path::Path,
    process::{Command, Stdio},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

const LIMIT: usize = 4096;

fn drain(mut input: impl Read, tail: &Mutex<VecDeque<u8>>) {
    let mut bytes = [0; LIMIT];
    while let Ok(size) = input.read(&mut bytes) {
        if size == 0 {
            break;
        }
        let mut log = tail.lock().unwrap();
        let overflow = (log.len() + size).saturating_sub(LIMIT);
        log.drain(..overflow);
        log.extend(&bytes[..size]);
    }
}

fn observe(command: &mut Command) -> Result<String> {
    let mut child = command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .context("The diagnostic launch failed")?;
    let stderr = child.stderr.take().context("Cannot read startup errors")?;
    let tail = Arc::new(Mutex::new(VecDeque::with_capacity(LIMIT)));
    let reader = {
        let buffer = Arc::clone(&tail);
        thread::spawn(move || drain(stderr, &buffer))
    };
    let start = Instant::now();
    let summary = loop {
        if let Some(status) = child.try_wait()? {
            let reason = match status.signal() {
                Some(signal) => format!("signal {signal}"),
                None => format!("exit code {}", status.code().unwrap_or_default()),
            };
            // Let buffered output arrive without waiting on inherited pipes.
            for _ in 0..10 {
                if reader.is_finished() {
                    break;
                }
                thread::sleep(Duration::from_millis(10));
            }
            break format!(
                "Closed after {:.2} s with {reason}.",
                start.elapsed().as_secs_f32()
            );
        }
        if start.elapsed() >= Duration::from_secs(8) {
            thread::spawn(move || {
                let _ = child.wait();
            });
            break "Still running after 8 seconds. The app was left open.".into();
        }
        thread::sleep(Duration::from_millis(50));
    };
    let mut log = tail.lock().unwrap();
    let output = String::from_utf8_lossy(log.make_contiguous());
    let message = output.trim();
    let detail = if message.is_empty() {
        "No standard error output."
    } else {
        message
    };
    Ok(format!("{summary}\n\n{detail}"))
}

pub fn launch(library: &Path, id: &str) -> Result<String> {
    let game = prepare(library, id)?;
    let app = game.path;
    let exe = field(&app.join("Info.plist"), "CFBundleExecutable")?;
    ensure!(
        !exe.contains(['/', '\\', '\0']) && !matches!(exe.as_str(), "" | "." | ".."),
        "Invalid executable"
    );
    let path = app.join(exe);
    ensure!(path.symlink_metadata()?.is_file(), "Missing executable");
    super::run(
        Command::new("/usr/bin/codesign")
            .args(["--verify", "--deep", "--strict"])
            .arg(&app),
    )?;
    let report = observe(Command::new(path).current_dir(&app))?;
    Ok(serde_json::to_string(&report)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captures_error_and_exit_code() {
        let report = observe(Command::new("/usr/bin/true").arg("test")).unwrap();
        assert!(report.contains("exit code 0") && report.contains("No standard error"));
        let report =
            observe(Command::new("/bin/ls").arg("/nonexistent-openipa-test-file")).unwrap();
        assert!(report.contains("exit code 1") && report.contains("nonexistent-openipa-test-file"));
    }

    #[test]
    fn bounded_tail() {
        let log = Mutex::new(VecDeque::new());
        let mut data = vec![0; LIMIT * 4];
        data.extend_from_slice(b"last");
        drain(&data[..], &log);
        let log = log.into_inner().unwrap();
        assert_eq!(log.len(), LIMIT);
        assert_eq!(log.back(), Some(&b't'));
    }
}
