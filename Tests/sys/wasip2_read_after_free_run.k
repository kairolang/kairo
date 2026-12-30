// A WASI preview 2 program reads after its heap has given pages back. The host
// takes the memory for the bytes from the program's own heap during the call,
// where a component that calls out to the host is stopped, so the heap makes no
// such call.

import std
import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::handle::RawHandle
import sys::os_str::OsStr

fn free_pages() {
    for round in 0..3 {
        var blocks: [[u8]]
        for i in 1..41 {
            var block: [u8]
            block.resize((1000 * i) as usize)
            blocks.push(block)
        }
    }
}

fn read_all(h: RawHandle) panic(FsError!) -> usize {
    var part:  [u8; 4096]
    var room:  [u8;]      = part[0..4096]
    var bytes: [u8]
    while true {
        const n = handle::read(h, &room)
        if n == 0 {
            return bytes.size()
        }

        for i in 0..n {
            bytes.push(part[i])
        }
    }
}

fn main() -> i32 {
    free_pages()
    try {
        std::println(f"stdin: {read_all(handle::stdin())}")
        var f = fs::open(OsStr::of("data"), fs::OpenOptions { read: true })
        std::println(f"file: {read_all(f.raw())}")
        if env::get(OsStr::of("GIVEN")) != null {
            std::println("env: seen")
        }
    } catch {
        return 1
    }

    return 0
}

// CHECK: stdin: 100001
// CHECK-NEXT: file: 100001
// CHECK-NEXT: env: seen

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, wasm-component-ld, wasmtime
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t.sys
// RUN: python3 -c "open(r'%t.dir/data', 'wb').write(bytes(100001))"
// RUN: env KAIRO_WASM_COMPONENT_LD=%wasm_component_ld %kairo --sys-dir %t.sys --target wasm32-wasip2 %s -o %t.wasm
// RUN: %wasmtime run --env GIVEN=1 --dir %t.dir::/ %t.wasm < %t.dir/data 2>&1 | %FileCheck %s
