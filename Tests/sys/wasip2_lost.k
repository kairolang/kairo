// On WASI preview 2 what wasi:sockets and WASI cannot give is a compile
// error with its reason, never a run-time failure: the modules TIERS loses
// for wasip2 stop at their reason, TCP_NODELAY, SO_LINGER and Unix socket
// addresses are unavailable functions, and there is no Unix family. Preview 1 (wasm32-wasi)
// keeps sys::net a compile error.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/use_lost.k || true; } 2>&1 | %FileCheck --check-prefix=LOST %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/use_unavailable.k || true; } 2>&1 | %FileCheck --check-prefix=UNAVAIL %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/use_unix_family.k || true; } 2>&1 | %FileCheck --check-prefix=FAMILY %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/wasip2_lib/use_net.k || true; } 2>&1 | %FileCheck --check-prefix=P1 %s
// LOST-DAG: error [R010E]: "dl does not exist on wasip2: a shared library needs a loader and a file system to load from"
// LOST-DAG: error [R010E]: "osthread does not exist on wasip2: WASI without wasi-threads runs one thread"
// LOST-DAG: error [R010E]: "pipe does not exist on wasip2: WASI has no call that makes a pipe, and sys has no stand-in for one there"
// LOST-DAG: error [R010E]: "process does not exist on wasip2: the tier runs one program and cannot start another"
// LOST-DAG: error [R010E]: "signal does not exist on wasip2: WASI delivers no signals"
// UNAVAIL-DAG: use_unavailable.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'set_nodelay' is unavailable: wasi:sockets has no TCP_NODELAY: the host decides when a stream's bytes go
// UNAVAIL-DAG: use_unavailable.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'nodelay' is unavailable: wasi:sockets has no TCP_NODELAY: the host decides when a stream's bytes go
// UNAVAIL-DAG: use_unavailable.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'set_linger' is unavailable: wasi:sockets has no SO_LINGER: a close always sends the rest in the background
// UNAVAIL-DAG: use_unavailable.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'unix' is unavailable: wasi:sockets has no Unix family: its sockets are TCP and UDP over IPv4 and IPv6
// P1: error [R010E]: "net does not exist on wasi: WASI preview 1 cannot create, bind or connect a socket, nor look up a name; target wasm32-wasip2, whose wasi:sockets can"
// FAMILY: use_unix_family.k:{{[0-9]+}}:{{[0-9]+}}: error [{{[A-Z0-9]+}}]: {{.*}}Unix
