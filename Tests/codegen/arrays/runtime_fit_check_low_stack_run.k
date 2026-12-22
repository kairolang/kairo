// A runtime array of more bytes than the stack pointer's own value takes the
// heap. On a 32-bit image whose stack sits low in memory the pointer is
// smaller than the per-array cap, and `sp - bytes` wraps to an address above
// any limit. wasm32 runs it: the stack is the bottom of linear memory, so a
// frame that took the array would trap. 32-bit bare metal has no host to run
// on: its IR checks that the subtraction is overflow-checked.

import std::io

ffi "c" fn kairo_test_low_limit()

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

@no_inline
fn here() -> usize {
    var h: u8 = 0
    return unsafe (&h as unsafe *u8) as usize
}

/// Fills a runtime array of `n` bytes; true when it sits in the frame.
@no_inline
fn take(n: usize) -> bool {
    var h: u8      = 3
    var a: [u8; n]
    for var i: usize = 0; i < n; ++i {
        a[i] = h
    }

    var pa = unsafe (&a[0] as unsafe *u8) as usize
    var ph = unsafe (&h as unsafe *u8) as usize
    var d  = if (pa > ph) => (pa - ph) else => ph - pa
    return d < 32768 && a[n - 1] == 3
}

/// Recurses until the stack is below address `floor`, then takes `n` bytes.
@no_inline
fn deep(floor: usize, n: usize) -> bool {
    var pad: [u8; 1024]
    pad[here() & 1023] = 1
    if here() > floor {
        return deep(floor, n) && pad[0] < 2
    }

    return take(n)
}

fn main() -> i32 {
    kairo_test_low_limit()
    var shallow = take(len_of(12000))
    var low     = deep(len_of(8192), len_of(12000))
    io::println(f"frame {shallow} {low}")
    return 0
}

// CHECK: frame true false

// IR: call { i32, i1 } @llvm.usub.with.overflow.i32(

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-wasm32-wasi, wasmtime
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s %S/runtime_stack_low.c --target=wasm32-wasi --wasm-stack-size=65536 -O1 -o %t.d/a.wasm
// RUN: %wasmtime %t.d/a.wasm | %FileCheck %s
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding -O0 --emit llvm-ir -o %t.d/bare.ll
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t.d/bare.ll
