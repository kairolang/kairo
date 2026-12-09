// sys::poll on WASI preview 2 with a file and stdin from a pipe that stays
// empty: the program wasi_poll_many_run.k runs on preview 1 runs unchanged,
// and no wait is held by a read that is not ready. (A socket's plain read,
// which wasi-libc's poll can call ready early, is in wasip2_lib/echo.k.)

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/wasi_poll_many_run.k -o %t.wasm
// RUN: sleep 3 | %wasmtime run --dir %t.dir::/data %t.wasm | %FileCheck %s
// CHECK: wasi poll ok
