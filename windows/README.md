# Prosa for Windows

The Windows version of Prosa, in the same repository as the Mac app (the Swift package at the
root). Specification: section numbers in the code refer to the Windows specification kept
outside the repository.

- `prosa-core/`: the rules shared with the Mac (transcript, echo removal, glossary, `.md`,
  AI prompt and schema). No Windows, no UI: `cargo test -p prosa-core` runs anywhere.
- `src-tauri/`: the app (Tauri 2): tray icon, WASAPI recording, whisper.cpp, AI services
  (keys over HTTP in `ai.rs`; the person's own account through the logged-in Claude Code or
  Antigravity CLI in `cli_ai.rs`).
- `ui/`: the settings window (plain HTML, no build step).
- `scripts/`: icon drawing (on a Mac) and the local-path check run on every build.

Build: GitHub Actions (`.github/workflows/windows.yml`) on `windows-latest`. It compiles
whisper.cpp from a fixed version, takes sherpa-onnx's own Windows build (voice separation;
checked by SHA-256), runs the tests and builds the NSIS installer. It then checks that a
synthetic two-voice meeting comes out as 2 people, times voice separation on 10- and 50-minute
files and dictation on 10 s and 60 s, and pastes into a window. A
`windows-v*` tag publishes a **pre-release**, never "latest": the Mac installer
(`scripts/get.sh`) downloads `releases/latest/download/Prosa.zip`.

Type-checking the Windows code from a Mac:

```
cargo test
touch src-tauri/binaries/whisper-cli-x86_64-pc-windows-msvc.exe
PROSA_TYPECHECK=1 cargo check -p prosa --target x86_64-pc-windows-msvc --no-default-features
```

(The last command reports one error inside `tauri::generate_context!`, which reads the host
system; everything else is checked for Windows.)

Test modes (WAV files must be inside `%LOCALAPPDATA%\Prosa`):
- `Prosa.exe --process <session folder>` turns a recording left in `%LOCALAPPDATA%\Prosa\sessions`
  into minutes, without the tray (as on the Mac);
- `Prosa.exe --voices <wav>` tells the voices apart (downloading the models the first time);
- `Prosa.exe --dictate <wav>` transcribes a WAV as a dictation, timed from "stop";
- `Prosa.exe --paste <text>` pastes into the app in front the way dictation does.

Instructions for testers (Portuguese): [LEIA-ME.md](LEIA-ME.md).
