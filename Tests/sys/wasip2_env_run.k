// wasi_env_run.k built for WASI preview 2.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasi_env_run.k -o %t.wasm
// RUN: %wasmtime run --env GIVEN=1 --env MIMALLOC_VERBOSE=1 %t.wasm 2>&1 | %FileCheck %S/wasi_env_run.k
