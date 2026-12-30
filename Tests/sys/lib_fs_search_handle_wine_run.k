// A directory handle for the `_at` calls alone on Windows, run under Wine.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_search_handle_run.k -o %t/search.exe --cache-dir %t/c
// RUN: env SYS_TEST_DIR=%t/d %wine %t/search.exe
