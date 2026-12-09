// A function a tier cannot have is a compile error naming the reason, never a
// failure at run time: env::set where the environment is WASI's copy of the
// host's or there is none, Poller::watch_exit where the tier cannot start a
// program, and the Poller's socket submissions where the tier has no sockets.
// WASI and the legacy tier (32-bit protected mode and 16-bit code); lib_unavailable_uefi.k has UEFI.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/unavail_lib/use_env_set.k 2>&1 || true; } | %FileCheck --check-prefix=SET %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/unavail_lib/use_env_set.k 2>&1 || true; } | %FileCheck --check-prefix=SET %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/unavail_lib/use_env_set.k 2>&1 || true; } | %FileCheck --check-prefix=SET %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/unavail_lib/use_poll_exit.k 2>&1 || true; } | %FileCheck --check-prefix=EXIT %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/unavail_lib/use_poll_exit.k 2>&1 || true; } | %FileCheck --check-prefix=EXIT %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/unavail_lib/use_poll_exit.k 2>&1 || true; } | %FileCheck --check-prefix=EXIT %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/unavail_lib/use_poll_sockets.k 2>&1 || true; } | %FileCheck --check-prefix=SOCK %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/unavail_lib/use_poll_sockets.k 2>&1 || true; } | %FileCheck --check-prefix=SOCK %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/unavail_lib/use_poll_sockets.k 2>&1 || true; } | %FileCheck --check-prefix=SOCK %s
// SET: use_env_set.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'set' is unavailable: WASI's environment is the host's copy, and a target with no OS has none
// EXIT: use_poll_exit.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'watch_exit' is unavailable: the tier runs one program and cannot start another, so there is no child to watch
// SOCK: use_poll_sockets.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'submit_accept' is unavailable: the tier has no sockets
// SOCK: error [SC396E]: 'submit_connect' is unavailable: the tier has no sockets
// SOCK: error [SC396E]: 'submit_recv' is unavailable: the tier has no sockets
// SOCK: error [SC396E]: 'submit_send' is unavailable: the tier has no sockets
