// The sys run tests of poll, threads, sync, the environment, arguments, the
// clocks, the random source and the system information built for
// x86_64-windows-gnu and run under Wine, from the programs that run on the
// host. sys::poll runs on the completion port; Wine has every call it needs
// except AF_UNIX sockets, which the net tests leave to a type check.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu -DKAIRO_SYS_TEST %S/lib_poll_run.k -o %t/poll.exe --cache-dir %t/c
// RUN: %wine %t/poll.exe | %FileCheck --check-prefix=POLL %s
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_osthread_run.k -o %t/osthread.exe --cache-dir %t/c
// RUN: %wine %t/osthread.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_sync_run.k -o %t/sync.exe --cache-dir %t/c
// RUN: %wine %t/sync.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_env_run.k -o %t/env.exe --cache-dir %t/c
// RUN: env -u SYS_TEST_ABSENT -u SYS_TEST_SE SYS_TEST_SET=value SYS_TEST_EMPTY= %wine %t/env.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_env_set_run.k -o %t/env_set.exe --cache-dir %t/c
// RUN: env -u SYS_ENV_SET %wine %t/env_set.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_args_run.k -o %t/args.exe --cache-dir %t/c
// RUN: %wine %t/args.exe first "two words" ""
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_time_run.k -o %t/time.exe --cache-dir %t/c
// RUN: %wine %t/time.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_rand_run.k -o %t/rand.exe --cache-dir %t/c
// RUN: %wine %t/rand.exe
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_info_run.k -o %t/info.exe --cache-dir %t/c
// RUN: %wine %t/info.exe
// POLL: backend: os
// POLL-NEXT: ok
