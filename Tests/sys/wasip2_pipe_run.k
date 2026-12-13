// sys::pipe on WASI preview 2: wasi_pipe_run.k, the preview 1 program of
// the pipe stand-in (the ring, would-block, BrokenPipe, and a pipe end in
// sys::poll beside stdin), runs unchanged.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasi_pipe_run.k -o %t.wasm
// RUN: sleep 3 | %wasmtime run %t.wasm | %FileCheck %S/wasi_pipe_run.k
