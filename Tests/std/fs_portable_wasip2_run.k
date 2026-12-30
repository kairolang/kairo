// fs_portable_run.k on WASI preview 2.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.d %t.wasm && mkdir %t.d
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --target wasm32-wasip2 %S/fs_portable_run.k -o %t.wasm
// RUN: %wasmtime run --dir %t.d::/ %t.wasm | %FileCheck %S/fs_portable_run.k
