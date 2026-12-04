# Third-party software in Prosa for Windows

Prosa for Windows is MIT-licensed (see LICENSE at the root of the repository). It includes or
downloads the following, each under its own license:

| What | Used for | License |
|---|---|---|
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) v1.9.6 (`whisper-cli.exe`, built from source in GitHub Actions) | Speech to text, on this PC | MIT |
| [Whisper](https://github.com/openai/whisper) model `ggml-small-q5_1.bin`, downloaded on first use from [Hugging Face](https://huggingface.co/ggerganov/whisper.cpp) | The speech model | MIT |
| [Tauri](https://tauri.app) 2 and its plugins (notification, single-instance) | Tray icon, settings window, installer | MIT or Apache-2.0 |
| [Microsoft Edge WebView2](https://developer.microsoft.com/microsoft-edge/webview2/) | Shows the settings window (part of Windows 11) | Microsoft software license |
| [cpal](https://github.com/RustAudio/cpal) | Microphone and system audio (WASAPI) | Apache-2.0 |
| [hound](https://github.com/ruuda/hound) | WAV files | Apache-2.0 |
| [ureq](https://github.com/algesten/ureq), [rustls](https://github.com/rustls/rustls) | HTTPS (model download, AI services) | MIT or Apache-2.0 (rustls: also ISC) |
| [serde](https://serde.rs), [chrono](https://github.com/chronotope/chrono), [sha2](https://github.com/RustCrypto/hashes), [dirs](https://github.com/dirs-dev/dirs-rs), [winreg](https://github.com/gentoo90/winreg-rs), [windows-sys](https://github.com/microsoft/windows-rs), [unicode-normalization](https://github.com/unicode-rs/unicode-normalization) | Support | MIT or Apache-2.0 |

The full list of Rust crates and versions is in `windows/Cargo.lock` in the repository.
