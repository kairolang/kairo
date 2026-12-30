// fs_portable_run.k on WASI preview 1.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi, wasmtime
// RUN: rm -rf %t.d %t.wasm && mkdir %t.d
// RUN: %kairo --target wasm32-wasi %S/fs_portable_run.k -o %t.wasm
// RUN: %wasmtime run --dir %t.d::/ %t.wasm | %FileCheck %S/fs_portable_run.k
