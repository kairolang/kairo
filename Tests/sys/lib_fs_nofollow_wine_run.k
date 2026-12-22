// lib_fs_nofollow_run.k built for Windows and run under Wine: the refusal is
// made from the opened handle there, through CreateFileW and, under a
// directory handle, NtCreateFile.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_nofollow_run.k -o %t/nofollow.exe --cache-dir %t/c
// RUN: env SYS_TEST_DIR=%t/d %wine %t/nofollow.exe
