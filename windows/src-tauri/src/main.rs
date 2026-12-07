// No console window in release builds: Prosa lives in the tray.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod ai;
mod app;
mod audio;
mod cli_ai;
mod creds;
mod dictation;
mod engine;
mod log;
mod machine;
mod paths;
mod pipeline;
mod session;
mod settings;
mod setup;
mod voices;
mod wav;
mod winput;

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
        // Test mode: who spoke when in one WAV inside %LOCALAPPDATA%\Prosa (the models are
        // downloaded first if needed). Prints one line: people, seconds taken, audio seconds.
        Some("--voices") => {
            let Some(wav) = args.get(2) else {
                eprintln!("usage: Prosa --voices <wav inside %LOCALAPPDATA%\\Prosa>");
                std::process::exit(2);
            };
            match voices::cli(std::path::Path::new(wav)) {
                Ok(line) => println!("{line}"),
                Err(e) => {
                    println!("error: {e}");
                    std::process::exit(1);
                }
            }
        }
        // Test modes for dictation: transcribe a WAV as a dictation (timed from "stop"), and paste
        // a text into the app in front the way dictation does.
        Some("--dictate") | Some("--paste") => {
            let Some(arg) = args.get(2) else {
                eprintln!("usage: Prosa --dictate <wav inside %LOCALAPPDATA%\\Prosa> | --paste <text>");
                std::process::exit(2);
            };
            let result = if args[1] == "--dictate" {
                dictation::cli(std::path::Path::new(arg))
            } else {
                dictation::paste_cli(arg)
            };
            match result {
                Ok(line) => println!("{line}"),
                Err(e) => {
                    println!("error: {e}");
                    std::process::exit(1);
                }
            }
        }
        // Support: writes the minutes of an invented two-line meeting with the AI chosen in
        // Settings, the same way as after a meeting, and says how long it took or what failed.
        Some("--test-summary") => match setup::test_summary(&settings::Settings::load()) {
            Ok(t) => println!("ok seconds={:.1} engine={} summary={}", t.seconds, t.label, t.summary),
            Err(e) => {
                println!("error: {e}");
                std::process::exit(1);
            }
        },
        _ => app::run(),
    }
}
