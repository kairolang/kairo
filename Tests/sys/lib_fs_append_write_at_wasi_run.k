// `write_at` on a file opened with `append`, on WASI preview 1. Preview 2
// writes at the offset there, and its handle's position reads as the end.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target wasm32-wasi %S/lib_fs_append_write_at_run.k -o %t/p1.wasm --cache-dir %t/c
// RUN: sh -c 'command -v wasmtime >/dev/null || { echo "no wasmtime: run skipped"; exit 0; }; wasmtime run --dir %t/d::/ %t/p1.wasm | %FileCheck %S/lib_fs_append_write_at_run.k'
