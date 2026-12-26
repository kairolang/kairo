// fs_empty_path on WASI preview 1 and 2, where wasi-libc reads an empty path
// as the directory it stands in.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.dir %t.wasm %t.p2.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %S/lib_fs_empty_path_run.k -A SC392 -o %t.wasm
// RUN: %wasmtime run --dir %t.dir::/ %t.wasm | %FileCheck %S/lib_fs_empty_path_run.k
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %S/lib_fs_empty_path_run.k -A SC392 -o %t.p2.wasm
// RUN: %wasmtime run --dir %t.dir::/ %t.p2.wasm | %FileCheck %S/lib_fs_empty_path_run.k
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %S/lib_fs_empty_path_links_run.k -o %t.links.wasm
// RUN: touch %t.dir/x && %wasmtime run --dir %t.dir::/ %t.links.wasm | %FileCheck %S/lib_fs_empty_path_links_run.k
