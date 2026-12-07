// No console window in release builds: Prosa lives in the tray.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod ai;
mod app;
mod audio;
mod cli_ai;
mod creds;
mod engine;
mod log;
mod machine;
mod paths;
mod pipeline;
mod session;
mod settings;
mod wav;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("--version") => println!("Prosa {}", env!("CARGO_PKG_VERSION")),
        // Test mode, like the Mac's: turns a session folder into minutes, without the tray.
        // The folder must be inside %LOCALAPPDATA%\Prosa\sessions; it is deleted when done.
        Some("--process") => {
            let Some(dir) = args.get(2) else {
                eprintln!("usage: Prosa --process <session folder>");
                std::process::exit(2);
            };
            let settings = settings::Settings::load();
            match pipeline::process(std::path::Path::new(dir), &settings, &|p| eprintln!("{p}")) {
                Ok(outcome) => println!("{}", outcome.file.display()),
                Err(e) => {
                    eprintln!("error: {e}");
                    std::process::exit(1);
                }
            }
        }
        _ => app::run(),
    }
}
