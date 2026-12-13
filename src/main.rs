use std::{env, path::PathBuf};
fn main() -> anyhow::Result<()> {
    let mut args = env::args().skip(1);
    let root = env::var_os("OPENIPA_LIBRARY")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var_os("HOME").unwrap())
                .join("Library/Application Support/OpenIPA/Apps")
        });
    println!(
        "{}",
        openipa::request(
            &args.next().unwrap_or_default(),
            &args.next().unwrap_or_default(),
            &root
        )?
    );
    Ok(())
}
