// Files and the console on wasm32-wasip2: the program wasi_fs_tty_run.k
// runs on preview 1 runs unchanged on preview 2, where its descriptors are
// wasi-libc's (wasi:filesystem) and sys reads and writes them through libc.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasi_fs_tty_run.k -o %t.wasm
// RUN: %wasmtime run --dir %t.dir::/data %t.wasm < /dev/null | %FileCheck %s
// CHECK: wasi tty ok
