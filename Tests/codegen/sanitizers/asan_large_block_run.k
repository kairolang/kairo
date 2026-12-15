// -fsanitize-address checks Kairo heap blocks of 128 KiB and more too: under
// mimalloc's AddressSanitizer tracking the runtime keeps every block in
// mimalloc, where a block is poisoned when freed. HEAP=alloc reads a 256 KiB
// block after its free; HEAP=grow reads the block of an array grown one
// element at a time past 128 KiB, after the array is dropped. Neither set:
// the program runs clean. Like asan_default_heap_run.k, the tracking needs
// compiler-rt's sanitizer/asan_interface.h beside %sanitizer_rt.

import builtin::base::alloc::*
ffi "c" import "stdlib.h"

eval BIG: usize = 256 * 1024

fn freed_alloc() -> unsafe *u8 {
    var unsafe *p = @alloc(size: BIG, align: 8)
    unsafe { *p = 1 }
    @free(size: BIG, align: 8) p
    return p
}

// The array's last block, freed when the array is dropped on return.
fn freed_grown() -> unsafe *u8 {
    var v: [u8]
    for var i: usize = 0; i < BIG; i += 1 {
        v.push(1)
    }

    var p: unsafe *u8 = &null
    unsafe {
        p = v.data() as unsafe *u8
    }

    return p
}

fn main() -> i32 {
    // The first byte of $HEAP: 0 when unset, 97 ('a') or 103 ('g').
    var mode: u8 = 0
    unsafe {
        var unsafe *w = getenv("HEAP")
        if w != &null {
            mode = *w as u8
        }
    }

    if mode == 0 {
        @free(size: BIG, align: 8) (@alloc(size: BIG, align: 8))
        return 0
    }

    var p: unsafe *u8 = &null
    if mode == 97 {
        p = freed_alloc()
    } else {
        p = freed_grown()
    }

    var x: u8 = 0
    unsafe {
        x = *p
    }

    return x - x
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// Waits on rt/heap.c keeping large blocks in mimalloc under MI_TRACK_ASAN:
// until then a large block is a mapping of its own that nothing poisons.
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe

// RUN: env HEAP=alloc ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/a.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/a.txt
// RUN: env HEAP=grow ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/g.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/g.txt
// CHECK: ERROR: AddressSanitizer: use-after-poison
// CHECK: READ of size 1
