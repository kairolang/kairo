// handle_set_mode on Windows: the read-only attribute through the handle, run
// under Wine.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_handle_set_mode_run.k -o %t/mode.exe --cache-dir %t/c
// RUN: env SYS_TEST_DIR=%t/d %wine %t/mode.exe
