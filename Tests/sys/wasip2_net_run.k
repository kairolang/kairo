// A wasm32-wasip2 program is a component (kld hands the link to
// wasm-component-ld), and its sockets work under wasmtime: a TCP echo
// through a listener in the same program, a UDP datagram, the address of
// localhost, and a receive sys::poll finishes on readiness
// (wasip2_lib/echo.k).

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasip2_lib/echo.k -o %t.wasm
// RUN: %wasmtime run -S inherit-network=y,allow-ip-name-lookup=y %t.wasm | %FileCheck %s
// CHECK: tcp echo: ping
// CHECK-NEXT: udp: datagram from the sender's port
// CHECK-NEXT: lookup localhost: loopback
// CHECK-NEXT: poll recv: ready
