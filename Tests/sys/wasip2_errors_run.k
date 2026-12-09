// Socket failures and limits on WASI preview 2 raise what they raise on the
// hosted targets: ConnectionRefused, AddrInUse and TimedOut for a send past
// its limit (wasip2_lib/errors.k), and a TCP and a UDP receive past theirs
// TimedOut while a non-blocking socket keeps would-block
// (net_timeout_run.k, the hosted test, unchanged). sys keeps both limits
// itself there: wasi:sockets has none on UDP.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.e.wasm %t.t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/errors.k -o %t.e.wasm
// RUN: %wasmtime run -S inherit-network=y %t.e.wasm | %FileCheck --check-prefix=ERR %s
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/net_timeout_run.k -o %t.t.wasm
// RUN: %wasmtime run -S inherit-network=y %t.t.wasm | %FileCheck --check-prefix=TIME %s
// ERR: errors ok
// TIME: ok
