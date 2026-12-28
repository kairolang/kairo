// A WASI program that is given environment variables starts, and reads them.
// MIMALLOC_* variables have no effect there, so the heap says nothing.
import sys::env
import sys::os_str::OsStr

fn main() -> i32 {
    var block: [i32]
    block.push(1)
    if env::get(OsStr::of("GIVEN")) == null {
        return 3
    }

    std::println("seen")
    return 0
}

// CHECK-NOT: mimalloc
// CHECK: seen
// CHECK-NOT: mimalloc

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi, wasmtime
// RUN: rm -rf %t.sys %t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %s -o %t.wasm
// RUN: %wasmtime run --env GIVEN=1 --env MIMALLOC_VERBOSE=1 %t.wasm 2>&1 | %FileCheck %s
