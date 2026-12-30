// fs_empty_path as a Windows program under Wine.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_empty_path_run.k -o %t/e.exe --cache-dir %t/c
// RUN: cd %t/d && %wine %t/e.exe | %FileCheck %S/lib_fs_empty_path_run.k
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_empty_path_links_run.k -o %t/l.exe --cache-dir %t/c
// RUN: touch %t/d/x && cd %t/d && %wine %t/l.exe | %FileCheck %S/lib_fs_empty_path_links_run.k
