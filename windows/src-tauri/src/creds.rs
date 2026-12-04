//! API keys in the Windows Credential Manager, as generic credentials with persistence on this
//! computer only (CRED_PERSIST_LOCAL_MACHINE, not roaming with the account: section 4.6).

const PREFIX: &str = "Prosa/key-";

#[cfg(windows)]
mod imp {
    use std::ptr;
    use windows_sys::Win32::Foundation::FILETIME;
    use windows_sys::Win32::Security::Credentials::{
        CredDeleteW, CredFree, CredReadW, CredWriteW, CREDENTIALW, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC,
    };

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    pub fn read(target: &str) -> Option<String> {
        let target = wide(target);
        let mut cred: *mut CREDENTIALW = ptr::null_mut();
        unsafe {
            if CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut cred) == 0 || cred.is_null() {
                return None;
            }
            let c = &*cred;
            let bytes = std::slice::from_raw_parts(c.CredentialBlob, c.CredentialBlobSize as usize).to_vec();
            CredFree(cred as *const _);
            String::from_utf8(bytes).ok()
        }
    }

    pub fn write(target: &str, secret: &str) -> bool {
        let target_w = wide(target);
        let user = wide("Prosa");
        let blob = secret.as_bytes();
        let cred = CREDENTIALW {
            Flags: 0,
            Type: CRED_TYPE_GENERIC,
            TargetName: target_w.as_ptr() as *mut u16,
            Comment: ptr::null_mut(),
            LastWritten: FILETIME {
                dwLowDateTime: 0,
                dwHighDateTime: 0,
            },
            CredentialBlobSize: blob.len() as u32,
            CredentialBlob: blob.as_ptr() as *mut u8,
            Persist: CRED_PERSIST_LOCAL_MACHINE,
            AttributeCount: 0,
            Attributes: ptr::null_mut(),
            TargetAlias: ptr::null_mut(),
            UserName: user.as_ptr() as *mut u16,
        };
        unsafe { CredWriteW(&cred, 0) != 0 }
    }

    pub fn delete(target: &str) {
        let target = wide(target);
        unsafe {
            CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0);
        }
    }
}

#[cfg(not(windows))]
mod imp {
    // Only for building and testing on other systems: keys are kept in memory.
    use std::collections::HashMap;
    use std::sync::Mutex;
    static STORE: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);

    pub fn read(target: &str) -> Option<String> {
        STORE.lock().ok()?.as_ref()?.get(target).cloned()
    }
    pub fn write(target: &str, secret: &str) -> bool {
        STORE
            .lock()
            .map(|mut s| s.get_or_insert_with(HashMap::new).insert(target.into(), secret.into()))
            .is_ok()
    }
    pub fn delete(target: &str) {
        if let Ok(mut s) = STORE.lock() {
            if let Some(map) = s.as_mut() {
                map.remove(target);
            }
        }
    }
}

pub fn read_key(provider: &str) -> Option<String> {
    imp::read(&format!("{PREFIX}{provider}")).filter(|k| !k.is_empty())
}

pub fn save_key(provider: &str, key: &str) -> bool {
    let key = key.trim();
    if key.is_empty() {
        imp::delete(&format!("{PREFIX}{provider}"));
        return true;
    }
    key.len() <= 2_000 && imp::write(&format!("{PREFIX}{provider}"), key)
}
