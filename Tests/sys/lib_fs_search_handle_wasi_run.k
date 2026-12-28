// A directory handle for the `_at` calls alone on the two WASI targets, which
// have no read permission: it opens, and what is under it is reached through
// it.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi, sysroot-wasm32-wasip2, wasm-component-ld
// RUN: rm -rf %t && mkdir -p %t/d %t/d2
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target wasm32-wasi %S/lib_fs_search_handle_run.k -o %t/p1.wasm --cache-dir %t/c
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t/sys --target wasm32-wasip2 %S/lib_fs_search_handle_run.k -o %t/p2.wasm --cache-dir %t/c
// RUN: sh -c 'command -v wasmtime >/dev/null || { echo "no wasmtime: run skipped"; exit 0; }; wasmtime run --dir %t/d::/data %t/p1.wasm && wasmtime run --dir %t/d2::/data %t/p2.wasm'
