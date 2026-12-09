// The sys run tests of files, handles, processes and standard handles built
// for x86_64-windows-gnu and run under Wine, from the programs that run on
// the host: the programs hold the Windows differences the docs allow (a mode
// of 0o666 or 0o444, 100 ns file times, a name that stays until the last
// handle closes, a killed child exiting with code 1, no signal status).

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_copy_run.k -o %t/copy.exe --cache-dir %t/c
// RUN: rm -rf %t/d && mkdir %t/d && env SYS_TEST_DIR=%t/d %wine %t/copy.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_times_locks_run.k -o %t/times.exe --cache-dir %t/c
// RUN: rm -rf %t/d && mkdir %t/d && env SYS_TEST_DIR=%t/d %wine %t/times.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_handle_fs_run.k -o %t/handle.exe --cache-dir %t/c
// RUN: rm -rf %t/d && mkdir %t/d && env SYS_TEST_DIR=%t/d %wine %t/handle.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_process_run.k -o %t/process.exe --cache-dir %t/c
// RUN: rm -rf %t/d && mkdir %t/d && env SYS_TEST_DIR=%t/d %wine %t/process.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_fs_nul_run.k -o %t/nulpath.exe --cache-dir %t/c
// RUN: rm -rf %t/d && mkdir %t/d && env SYS_TEST_DIR=%t/d %wine %t/nulpath.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/proc_lib/quote_round_trip.k -o %t/quote.exe --cache-dir %t/c
// RUN: %wine %t/quote.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_std_handle_discard_run.k -o %t/discard.exe --cache-dir %t/c
// RUN: env -u SYS_TEST_BAD %wine %t/discard.exe 1>&- 2>&-
// RUN: env SYS_TEST_BAD=1 not %wine %t/discard.exe 2>&1 | %FileCheck %s
// CHECK: sys: a call was given a handle that is not open
