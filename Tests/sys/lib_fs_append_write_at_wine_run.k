// `write_at` on a file opened with `append`, on Windows, run under Wine.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_append_write_at_run.k -o %t/append.exe --cache-dir %t/c
// RUN: cd %t/d && %wine %t/append.exe | %FileCheck %S/lib_fs_append_write_at_run.k
