//! The Windows pieces dictation needs: the global shortcut (pressed and released), the clipboard
//! (saved, replaced and given back), Ctrl+V into the app in front, and whether the person typed or
//! clicked. Only built on Windows; elsewhere every call fails, so the rest still compiles.

use prosa_core::dictation::Shortcut;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyEvent {
    Pressed,
    Released,
}

/// What was on the clipboard, format by format (only formats held as plain memory).
#[derive(Default)]
pub struct SavedClipboard {
    formats: Vec<(u32, Vec<u8>)>,
}

#[cfg(windows)]
mod imp {
    use super::*;
    use std::sync::mpsc;
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Foundation::{CloseHandle, GlobalFree, HANDLE, HWND};
    use windows_sys::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
    use windows_sys::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, EnumClipboardFormats, GetClipboardData, GetClipboardSequenceNumber, OpenClipboard,
        RegisterClipboardFormatW, SetClipboardData,
    };
    use windows_sys::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock, GMEM_MOVEABLE};
    use windows_sys::Win32::System::Threading::{
        GetCurrentProcessId, GetCurrentThreadId, OpenProcess, OpenProcessToken, PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        GetAsyncKeyState, GetLastInputInfo, RegisterHotKey, SendInput, UnregisterHotKey, INPUT, INPUT_0, INPUT_KEYBOARD,
        KEYBDINPUT, KEYEVENTF_KEYUP, LASTINPUTINFO, MOD_ALT, MOD_CONTROL, MOD_NOREPEAT, MOD_SHIFT, MOD_WIN, VK_CONTROL, VK_LWIN,
        VK_MENU, VK_RWIN, VK_SHIFT,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetForegroundWindow, GetMessageW, GetWindowThreadProcessId, PostThreadMessageW, MSG, WM_HOTKEY, WM_QUIT,
    };

    const CF_UNICODETEXT: u32 = 13;
    /// Formats whose data is not plain memory (bitmaps, metafiles, palettes, owner-drawn).
    const NOT_MEMORY: [u32; 8] = [2, 3, 9, 14, 0x80, 0x82, 0x83, 0x8E];
    const MAX_SAVED_BYTES: usize = 64 * 1024 * 1024;

    /// The shortcut, registered on its own thread. Dropping it unregisters it.
    pub struct Hotkey {
        thread_id: u32,
    }

    impl Drop for Hotkey {
        fn drop(&mut self) {
            unsafe {
                PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0);
            }
        }
    }

    /// Registers the shortcut. `on` hears each press and its release (the key is watched until it
    /// goes up). Fails when another app already uses the same shortcut.
    pub fn register(shortcut: &Shortcut, on: impl Fn(KeyEvent) + Send + 'static) -> Result<Hotkey, String> {
        let mut modifiers = MOD_NOREPEAT;
        if shortcut.ctrl {
            modifiers |= MOD_CONTROL;
        }
        if shortcut.alt {
            modifiers |= MOD_ALT;
        }
        if shortcut.shift {
            modifiers |= MOD_SHIFT;
        }
        if shortcut.win {
            modifiers |= MOD_WIN;
        }
        let vk = shortcut.virtual_key() as u32;
        let (tx, rx) = mpsc::channel::<Result<u32, String>>();
        std::thread::Builder::new()
            .name("dictation-shortcut".into())
            .spawn(move || unsafe {
                let thread_id = GetCurrentThreadId();
                if RegisterHotKey(std::ptr::null_mut(), 1, modifiers, vk) == 0 {
                    let _ = tx.send(Err(std::io::Error::last_os_error().to_string()));
                    return;
                }
                let _ = tx.send(Ok(thread_id));
                let mut msg: MSG = std::mem::zeroed();
                while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                    if msg.message == WM_HOTKEY {
                        on(KeyEvent::Pressed);
                        let start = Instant::now();
                        // Watch the key until it is released (or 11 minutes, past the longest dictation).
                        while (GetAsyncKeyState(vk as i32) as u16 & 0x8000) != 0 && start.elapsed() < Duration::from_secs(660) {
                            std::thread::sleep(Duration::from_millis(10));
                        }
                        on(KeyEvent::Released);
                    }
                }
                UnregisterHotKey(std::ptr::null_mut(), 1);
            })
            .map_err(|e| e.to_string())?;
        match rx.recv_timeout(Duration::from_secs(5)) {
            Ok(Ok(thread_id)) => Ok(Hotkey { thread_id }),
            Ok(Err(e)) => Err(e),
            Err(_) => Err("the shortcut thread did not answer".into()),
        }
    }

    struct Open;
    impl Drop for Open {
        fn drop(&mut self) {
            unsafe {
                CloseClipboard();
            }
        }
    }

    /// Opens the clipboard, retrying a moment if another app has it open.
    fn open() -> Result<Open, String> {
        for _ in 0..25 {
            if unsafe { OpenClipboard(std::ptr::null_mut()) } != 0 {
                return Ok(Open);
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        Err("the clipboard is busy (another app has it open)".into())
    }

    pub fn save() -> SavedClipboard {
        let mut saved = SavedClipboard::default();
        let Ok(_open) = open() else { return saved };
        let mut total = 0usize;
        let mut format = 0u32;
        loop {
            format = unsafe { EnumClipboardFormats(format) };
            if format == 0 {
                break;
            }
            if NOT_MEMORY.contains(&format) {
                continue;
            }
            unsafe {
                let handle = GetClipboardData(format);
                if handle.is_null() {
                    continue;
                }
                let size = GlobalSize(handle);
                if size == 0 || total + size > MAX_SAVED_BYTES {
                    continue;
                }
                let pointer = GlobalLock(handle) as *const u8;
                if pointer.is_null() {
                    continue;
                }
                let bytes = std::slice::from_raw_parts(pointer, size).to_vec();
                GlobalUnlock(handle);
                total += size;
                saved.formats.push((format, bytes));
            }
        }
        saved
    }

    unsafe fn put(format: u32, bytes: &[u8]) -> bool {
        let handle = GlobalAlloc(GMEM_MOVEABLE, bytes.len().max(1));
        if handle.is_null() {
            return false;
        }
        let pointer = GlobalLock(handle) as *mut u8;
        if pointer.is_null() {
            GlobalFree(handle);
            return false;
        }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), pointer, bytes.len());
        GlobalUnlock(handle);
        if SetClipboardData(format, handle as HANDLE).is_null() {
            GlobalFree(handle);
            return false;
        }
        true
    }

    pub fn restore(saved: &SavedClipboard) -> Result<(), String> {
        let _open = open()?;
        unsafe {
            EmptyClipboard();
            for (format, bytes) in &saved.formats {
                put(*format, bytes);
            }
        }
        Ok(())
    }

    /// Puts `text` on the clipboard and returns the clipboard's sequence number after it. With
    /// `transient`, it is kept out of the clipboard history (Win+V) and cloud clipboard.
    pub fn set_text(text: &str, transient: bool) -> Result<u32, String> {
        {
            let _open = open()?;
            write_text(text, transient)?;
        }
        // Read after closing: the number changes as the clipboard is closed with new data.
        Ok(sequence())
    }

    fn write_text(text: &str, transient: bool) -> Result<(), String> {
        let wide: Vec<u16> = text.encode_utf16().chain(std::iter::once(0)).collect();
        let bytes: Vec<u8> = wide.iter().flat_map(|u| u.to_le_bytes()).collect();
        unsafe {
            EmptyClipboard();
            if !put(CF_UNICODETEXT, &bytes) {
                return Err("could not put the text on the clipboard".into());
            }
            if transient {
                for name in [
                    "ExcludeClipboardContentFromMonitorProcessing",
                    "CanIncludeInClipboardHistory",
                    "CanUploadToCloudClipboard",
                ] {
                    let wide_name: Vec<u16> = name.encode_utf16().chain(std::iter::once(0)).collect();
                    let format = RegisterClipboardFormatW(wide_name.as_ptr());
                    // The first one only needs to be present; the other two say "no" with a 0 DWORD.
                    put(format, &0u32.to_le_bytes());
                }
            }
        }
        Ok(())
    }

    pub fn sequence() -> u32 {
        unsafe { GetClipboardSequenceNumber() }
    }

    /// Waits until Ctrl, Alt, Shift and Win are up (the shortcut's keys), so Ctrl+V is not read
    /// as Ctrl+Alt+V. Gives up after `timeout`.
    pub fn wait_for_modifiers_released(timeout: Duration) {
        let start = Instant::now();
        while start.elapsed() < timeout {
            let down = [VK_CONTROL, VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN]
                .iter()
                .any(|vk| unsafe { GetAsyncKeyState(*vk as i32) as u16 & 0x8000 != 0 });
            if !down {
                return;
            }
            std::thread::sleep(Duration::from_millis(15));
        }
    }

    /// Why Ctrl+V cannot reach the app in front, if it cannot: no window, Prosa itself, or an app
    /// running as administrator (Windows does not let a normal app send it keys).
    pub fn cannot_paste_reason() -> Option<String> {
        unsafe {
            let window: HWND = GetForegroundWindow();
            if window.is_null() {
                return Some("no window is in front".into());
            }
            let mut pid = 0u32;
            GetWindowThreadProcessId(window, &mut pid);
            if pid == GetCurrentProcessId() {
                return Some("Prosa's own window is in front".into());
            }
            let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
            if process.is_null() {
                return Some("the app in front runs as administrator".into());
            }
            let mut token: HANDLE = std::ptr::null_mut();
            let opened = OpenProcessToken(process, TOKEN_QUERY, &mut token) != 0;
            CloseHandle(process);
            if !opened {
                return Some("the app in front runs as administrator".into());
            }
            let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
            let mut size = 0u32;
            let ok = GetTokenInformation(
                token,
                TokenElevation,
                &mut elevation as *mut _ as *mut core::ffi::c_void,
                std::mem::size_of::<TOKEN_ELEVATION>() as u32,
                &mut size,
            ) != 0;
            CloseHandle(token);
            if ok && elevation.TokenIsElevated != 0 && !crate::machine::is_elevated() {
                return Some("the app in front runs as administrator".into());
            }
        }
        None
    }

    fn key(vk: u16, up: bool) -> INPUT {
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: vk,
                    wScan: 0,
                    dwFlags: if up { KEYEVENTF_KEYUP } else { 0 },
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        }
    }

    /// Presses Ctrl+V in the app in front.
    pub fn press_ctrl_v() -> Result<(), String> {
        let inputs = [
            key(VK_CONTROL, false),
            key(0x56, false),
            key(0x56, true),
            key(VK_CONTROL, true),
        ];
        let sent = unsafe { SendInput(inputs.len() as u32, inputs.as_ptr(), std::mem::size_of::<INPUT>() as i32) };
        if sent as usize != inputs.len() {
            return Err(format!("Windows took {sent} of the 4 key presses"));
        }
        Ok(())
    }

    /// The tick count (ms) of the person's last key press or click.
    pub fn last_input_tick() -> u32 {
        let mut info = LASTINPUTINFO {
            cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32,
            dwTime: 0,
        };
        unsafe {
            GetLastInputInfo(&mut info);
        }
        info.dwTime
    }
}

#[cfg(windows)]
pub use imp::*;

#[cfg(not(windows))]
mod imp {
    use super::*;
    use std::time::Duration;
    const NO: &str = "only on Windows";
    pub struct Hotkey;
    pub fn register(_: &Shortcut, _: impl Fn(KeyEvent) + Send + 'static) -> Result<Hotkey, String> {
        Err(NO.into())
    }
    pub fn save() -> SavedClipboard {
        SavedClipboard::default()
    }
    pub fn restore(_: &SavedClipboard) -> Result<(), String> {
        Err(NO.into())
    }
    pub fn set_text(_: &str, _: bool) -> Result<u32, String> {
        Err(NO.into())
    }
    pub fn sequence() -> u32 {
        0
    }
    pub fn wait_for_modifiers_released(_: Duration) {}
    pub fn cannot_paste_reason() -> Option<String> {
        Some(NO.into())
    }
    pub fn press_ctrl_v() -> Result<(), String> {
        Err(NO.into())
    }
    pub fn last_input_tick() -> u32 {
        0
    }
}

#[cfg(not(windows))]
pub use imp::*;

/// Puts `text` in the app in front: copies it, presses Ctrl+V, then gives the clipboard back.
/// When pasting cannot work, the text stays on the clipboard for the person to paste, and the
/// error says why.
pub fn paste(text: &str) -> Result<(), String> {
    use std::time::Duration;
    if let Some(reason) = cannot_paste_reason() {
        set_text(text, false)?;
        return Err(reason);
    }
    let saved = save();
    let ours = set_text(text, true)?;
    wait_for_modifiers_released(Duration::from_secs(1));
    if let Err(e) = press_ctrl_v() {
        set_text(text, false)?;
        return Err(e);
    }
    // Give the app time to read the clipboard, then put back what was there before, unless
    // something else was copied meanwhile.
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(600));
        if sequence() == ours {
            if let Err(e) = restore(&saved) {
                crate::log::error(format!("Dictation: could not give the clipboard back ({e})."));
            }
        }
    });
    Ok(())
}
