//! User-initiated diagnostic run. Keep bounded output in memory only.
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

const LIMIT: usize = 16 * 1024;
const READ_SIZE: usize = 4096;

#[derive(Default)]
struct Capture {
    head: Vec<u8>,
    tail: VecDeque<u8>,
    omitted: bool,
    exception: Option<String>,
    partial: Vec<u8>,
    images: Vec<String>,
    initializers: Vec<String>,
}

impl Capture {
    fn append(&mut self, bytes: &[u8]) {
        let n = (LIMIT - self.head.len()).min(bytes.len());
        self.head.extend_from_slice(&bytes[..n]);
        self.tail.extend(&bytes[n..]);
        if self.tail.len() > LIMIT {
            self.omitted = true;
            self.tail.drain(..self.tail.len() - LIMIT);
        }
    }

    // dyld interleaves image records, initializer messages and real errors.
    // Discard only recognized trace records. Never treat missing trace data
    // as proof of a missing dependency.
    fn trace(&mut self, line: &[u8], app: &Path) -> bool {
        let Ok(text) = std::str::from_utf8(line) else {
            return false;
        };
        let Some((_, record)) = text
            .trim_end()
            .strip_prefix("dyld[")
            .and_then(|s| s.split_once("]: "))
        else {
            return false;
        };
        if record.starts_with("move loaded to delayed: ")
            || record.starts_with("move delayed to loaded: ")
        {
            return true;
        }
        let (list, path) =
            if let Some((_, path)) = record.strip_prefix('<').and_then(|s| s.split_once("> /")) {
                (&mut self.images, Path::new("/").join(path))
            } else if let Some((_, path)) = record
                .strip_prefix("running initializer ")
                .and_then(|s| s.split_once(" in /"))
            {
                (&mut self.initializers, Path::new("/").join(path))
            } else {
                return false;
            };
        if let Ok(name) = path.strip_prefix(app) {
            let name = name.to_string_lossy();
            if list.len() < 32 && name.len() <= 512 && !list.iter().any(|s| s == &name) {
                list.push(name.into_owned());
            }
        }
        true
    }

    fn receive(&mut self, bytes: &[u8], app: Option<&Path>) {
        let Some(app) = app else {
            self.append(bytes);
            return;
        };
        for chunk in bytes.split_inclusive(|&b| b == b'\n') {
            self.partial.extend_from_slice(chunk);
            if chunk.ends_with(b"\n") || self.partial.len() >= LIMIT {
                let mut line = std::mem::take(&mut self.partial);
                if !self.trace(&line, app) {
                    let text = String::from_utf8_lossy(&line);
                    if text.contains("reason:")
                        || text.contains("Terminating app due to uncaught exception")
                    {
                        self.exception = Some(text.trim().chars().take(2048).collect());
                    }
                    self.append(&line);
                }
                line.clear();
                self.partial = line;
            }
        }
    }

    fn text(&self) -> String {
        let mut bytes = self.head.clone();
        if self.omitted {
            bytes.extend_from_slice(b"\n[... middle of output omitted ...]\n");
        }
        bytes.extend(&self.tail);
        bytes.extend(&self.partial);
        String::from_utf8_lossy(&bytes).trim().to_string()
    }
}

fn drain(
    mut input: impl Read + Send + 'static,
    app: Option<&Path>,
) -> (Arc<Mutex<Capture>>, thread::JoinHandle<()>) {
    let capture = Arc::new(Mutex::new(Capture::default()));
    let buffer = capture.clone();
    let app = app.map(Path::to_owned);
    let reader = thread::spawn(move || {
        let mut bytes = [0; READ_SIZE];
        while let Ok(size) = input.read(&mut bytes) {
            if size == 0 {
                break;
            }
            buffer
                .lock()
                .unwrap()
                .receive(&bytes[..size], app.as_deref());
        }
    });
    (capture, reader)
}

fn keychain_failure(exception: Option<&str>, errors: &str) -> bool {
    exception.is_some_and(|reason| {
        let reason = reason.to_ascii_lowercase();
        reason.contains("couldn't add the keychain item")
            || reason.contains("failed to add keychain item")
    }) || errors.contains("errSecMissingEntitlement")
        && errors.lines().any(|line| {
            let line = line.to_ascii_lowercase();
            line.contains("keychain") || line.contains("secitem")
        })
}

fn observe(command: &mut Command, app: &Path) -> Result<String> {
    let mut child = command
        .env("DYLD_PRINT_LIBRARIES", "1")
        .env("DYLD_PRINT_INITIALIZERS", "1")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .context("The diagnostic launch failed")?;
    let (stdout, out_reader) = drain(
        child.stdout.take().context("Cannot read startup output")?,
        None,
    );
    let (stderr, err_reader) = drain(
        child.stderr.take().context("Cannot read startup errors")?,
        Some(app),
    );
    let start = Instant::now();
    let summary = loop {
        if let Some(status) = child.try_wait()? {
            let elapsed = start.elapsed().as_secs_f32();
            let reason = match status.signal() {
                Some(signal) => format!("signal {signal}"),
                None => format!("exit code {}", status.code().unwrap_or_default()),
            };
            // Let buffered output arrive without waiting on inherited pipes.
            for _ in 0..10 {
                if out_reader.is_finished() && err_reader.is_finished() {
                    break;
                }
                thread::sleep(Duration::from_millis(10));
            }
            break format!("Closed after {elapsed:.2} s with {reason}.");
        }
        if start.elapsed() >= Duration::from_secs(8) {
            thread::spawn(move || {
                let _ = child.wait();
            });
            break "Still running after 8 seconds. The app was left open.".into();
        }
        thread::sleep(Duration::from_millis(50));
    };
    let mut sections = vec![summary];
    let err = stderr.lock().unwrap();
    if let Some(reason) = &err.exception {
        sections.push(format!("Exception detail\n{reason}"));
    }
    let errors = err.text();
    if keychain_failure(err.exception.as_deref(), &errors) {
        sections.push("Keychain compatibility\nThe app reported a Keychain failure. OpenIPA’s ad hoc signing does not provide a provisioned Keychain access group. Changing the bundle ID cannot grant one. You may need a developer-provisioned Mac build. If you have a working installation in PlayCover, choose Open in PlayCover… and start the game there.".into());
    }
    if err.images.is_empty() {
        sections.push(
            "No bundled image trace available. Use Inspect Libraries to check the installed files."
                .into(),
        );
    } else {
        sections.push(format!("Loaded from this app\n{}", err.images.join("\n")));
    }
    if !err.initializers.is_empty() {
        sections.push(format!(
            "Initializers started (completion unknown)\n{}",
            err.initializers.join("\n")
        ));
    }
    let output = stdout.lock().unwrap().text();
    if errors.is_empty() && output.is_empty() {
        sections.push("No standard error or standard output.".into());
    }
    if !errors.is_empty() {
        sections.push(format!("Standard error\n{errors}"));
    }
    if !output.is_empty() {
        sections.push(format!("Standard output\n{output}"));
    }
    Ok(sections.join("\n\n"))
}

pub fn launch(library: &Path, id: &str) -> Result<String> {
    let game = prepare(library, id)?;
    let app = game.path.canonicalize()?;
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
    let identifier = field(&app.join("Info.plist"), "CFBundleIdentifier")?;
    let output = observe(Command::new(path).current_dir(&app), &app)?;
    let report = format!("Tested OpenIPA copy · {identifier}\n{output}");
    Ok(serde_json::to_string(&report)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captures_both_streams_and_exit_code() {
        let app = Path::new("/Example.app");
        let report = observe(&mut Command::new("/usr/bin/true"), app).unwrap();
        assert!(report.contains("exit code 0") && report.contains("No standard error"));
        let report = observe(
            Command::new("/bin/sh").args(["-c", "printf ready; printf failure >&2; exit 1"]),
            app,
        )
        .unwrap();
        assert!(
            report.contains("exit code 1")
                && report.contains("Standard output\nready")
                && report.contains("Standard error\nfailure")
        );
    }

    #[test]
    fn traces_only_this_bundle_and_keeps_errors() {
        let app = Some(Path::new("/Test App/Example.app"));
        let mut log = Capture::default();
        let data = b"dyld[1]: move loaded to delayed: Example\ndyld[1]: <UUID> /usr/lib/libSystem.B.dylib\ndyld[1]: <UUID> /Test App/Example.app/Score.dylib\ndyld[1]: running initializer 0x123 in /Test App/Example.app/Score.dylib\ndyld[1]: Library not loaded: Other\nlast";
        for part in data.chunks(5) {
            log.receive(part, app);
        }
        assert_eq!(log.images, ["Score.dylib"]);
        assert_eq!(log.initializers, ["Score.dylib"]);
        assert_eq!(log.text(), "dyld[1]: Library not loaded: Other\nlast");
    }

    #[test]
    fn preserves_exception_amid_long_stack_traces() {
        let mut log = Capture::default();
        let app = Some(Path::new("/App"));
        log.receive(b"Starting app\n", app);
        for _ in 0..5000 {
            log.receive(b"Startup line\n", app);
        }
        let reason = b"Terminating app due to uncaught exception 'NSException', reason: 'test'\n";
        for part in reason.chunks(4) {
            log.receive(part, app);
        }
        for _ in 0..5000 {
            log.receive(b"UIKit stack frame\n", app);
        }
        log.receive(b"terminated", app);
        assert!(log.text().starts_with("Starting app"));
        assert!(log.text().ends_with("terminated"));
        assert!(log.exception.as_deref().unwrap().contains("reason: 'test'"));
    }

    #[test]
    fn distinguishes_keychain_failures_from_unrelated_messages() {
        assert!(keychain_failure(
            Some("reason: 'Couldn't add the Keychain Item.'"),
            ""
        ));
        assert!(keychain_failure(
            None,
            "Keychain write failed with errSecMissingEntitlement"
        ));
        assert!(!keychain_failure(None, "Keychain initialized"));
        assert!(!keychain_failure(
            Some("unrelated exception"),
            "errSecMissingEntitlement"
        ));
    }

    #[test]
    fn bounded_tail() {
        let mut log = Capture::default();
        for _ in 0..5 {
            log.receive(&[b'a'; LIMIT], Some(Path::new("/App")));
        }
        log.receive(b"last", Some(Path::new("/App")));
        let text = log.text();
        assert!(text.len() < LIMIT * 2 + 100);
        assert!(text.contains("middle of output omitted"));
        assert!(text.ends_with("last"));
    }
}
