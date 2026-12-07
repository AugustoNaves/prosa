fn main() {
    // PROSA_TYPECHECK=1 skips the Windows resource step (it needs the Windows resource compiler),
    // so the Windows code can be type-checked from a Mac. Real builds never set it.
    println!("cargo:rerun-if-env-changed=PROSA_TYPECHECK");
    if std::env::var_os("PROSA_TYPECHECK").is_some() {
        return;
    }
    tauri_build::build()
}
