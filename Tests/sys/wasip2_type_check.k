// WASI preview 2 (wasm32-wasip2) has sys::net, the socket operations of
// sys::poll and sys::fs: every function wasip2_lib/use_net.k calls
// type-checks there, and a program of TCP, UDP and poll compiles to an
// object. The generator gives wasip2 its own column, and a `wasi` line
// still covers it where no `wasip2` line is written.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2
// RUN: rm -rf %t.sys %t.o
// RUN: python3 %S/../../Scripts/sys_gen.py matrix | %FileCheck --check-prefix=MATRIX %s
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasip2 -c %S/wasip2_lib/echo.k -o %t.o 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: test -s %t.o
// MATRIX: handle::read read read read read hand:read_else ReadFile read hand:read_wasi hand:read_else hand:read_else hand:read_else
// MATRIX: net::accept accept4 hand:accept_darwin accept4 accept4 hand:accept_uefi hand:accept_windows accept4 lost lost lost lost
// MATRIX: net::connect hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_uefi connect hand:connect_wasip2 lost lost lost lost
// MATRIX: net::nodelay hand:nodelay_posix hand:nodelay_posix hand:nodelay_posix hand:nodelay_posix hand:nodelay_uefi hand:nodelay_windows unavailable lost lost lost lost
// CLEAN-NOT: error
// CLEAN-NOT: warning
