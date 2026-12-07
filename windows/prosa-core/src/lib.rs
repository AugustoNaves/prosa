//! Prosa's rules, shared with the Mac app (Swift) and written again here in Rust.
//! Nothing in this crate knows about Windows, audio devices or windows on screen, so it can be
//! tested anywhere. Each module names the Swift file whose behaviour it follows.

pub mod dictation;
pub mod glossary;
pub mod markdown;
pub mod minutes;
pub mod strings;
pub mod text;
pub mod transcript;
pub mod voices;
pub mod whisper;
