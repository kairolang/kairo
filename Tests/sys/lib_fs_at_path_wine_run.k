// lib_fs_at_path_run.k built for Windows and run under Wine, where a path under
// a handle that NT cannot take is joined with the handle's path.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_at_path_run.k -o %t/at.exe --cache-dir %t/c
// RUN: env SYS_TEST_DIR=%t/d %wine %t/at.exe
