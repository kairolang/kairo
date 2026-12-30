// fs_portable_run.k as a Windows program under Wine.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: %kairo --target=x86_64-windows-gnu %S/fs_portable_run.k -o %t/fs.exe --cache-dir %t/c
// RUN: cd %t/d && %wine %t/fs.exe | %FileCheck %S/fs_portable_run.k
