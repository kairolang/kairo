// lib_fs_create_dir_at_run.k built for WASI, over wasi-libc in a preopened
// directory. A wasm32-wasi module only runs under a WASI runtime, so the run is
// skipped where wasmtime is not installed; the compile and the link are not.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %S/lib_fs_create_dir_at_run.k -o %t.wasm
// RUN: sh -c 'command -v wasmtime >/dev/null || { echo "no wasmtime: run skipped"; exit 0; }; wasmtime run --dir %t.dir::/data %t.wasm'
