//! A description of this computer for the log: the Windows version, processor, cores and memory.
//! It is what makes the speed measurement of a test useful.

#[cfg(windows)]
pub fn describe() -> String {
    use winreg::enums::HKEY_LOCAL_MACHINE;
    use winreg::RegKey;
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let read = |path: &str, name: &str| -> String {
        hklm.open_subkey(path)
            .and_then(|k| k.get_value::<String, _>(name))
            .unwrap_or_default()
    };
    let nt = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
    let product = read(nt, "ProductName");
    let display = read(nt, "DisplayVersion");
    let build = read(nt, "CurrentBuild");
    let cpu = read("HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", "ProcessorNameString");
    let ram_gb = unsafe {
        use windows_sys::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
        let mut status: MEMORYSTATUSEX = std::mem::zeroed();
        status.dwLength = std::mem::size_of::<MEMORYSTATUSEX>() as u32;
        if GlobalMemoryStatusEx(&mut status) != 0 {
            status.ullTotalPhys as f64 / 1_073_741_824.0
        } else {
            0.0
        }
    };
    // Windows 11 still says "Windows 10" in ProductName; the build number tells them apart.
    format!(
        "{product} {display} (build {build}), {}, {} logical processors, {ram_gb:.1} GB RAM",
        cpu.trim(),
        logical_processors()
    )
}

#[cfg(not(windows))]
pub fn describe() -> String {
    format!(
        "{} {}, {} logical processors",
        std::env::consts::OS,
        std::env::consts::ARCH,
        logical_processors()
    )
}

pub fn logical_processors() -> usize {
    std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4)
}

/// Threads for whisper: about one per physical core (half the logical ones), 2 to 8.
pub fn whisper_threads() -> usize {
    (logical_processors() / 2).clamp(2, 8)
}

/// Threads for a dictation: the person is waiting for the text, so all logical processors, 2 to 8.
pub fn dictation_threads() -> usize {
    logical_processors().clamp(2, 8)
}

/// Keeps the PC from falling asleep while the minutes are being written.
pub struct KeepAwake;

impl KeepAwake {
    pub fn new() -> KeepAwake {
        #[cfg(windows)]
        unsafe {
            use windows_sys::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};
            SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED);
        }
        KeepAwake
    }
}

impl Drop for KeepAwake {
    fn drop(&mut self) {
        #[cfg(windows)]
        unsafe {
            use windows_sys::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS};
            SetThreadExecutionState(ES_CONTINUOUS);
        }
    }
}

/// True when Prosa itself runs as administrator.
#[cfg(windows)]
pub fn is_elevated() -> bool {
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
    use windows_sys::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
    use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
    unsafe {
        let mut token: HANDLE = std::ptr::null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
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
        ok && elevation.TokenIsElevated != 0
    }
}

#[cfg(not(windows))]
pub fn is_elevated() -> bool {
    false
}
