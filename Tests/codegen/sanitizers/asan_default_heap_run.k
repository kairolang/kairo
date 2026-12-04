// -fsanitize-address on the default heap: the program starts, C's malloc is
// the sanitizer's, and Kairo's own blocks come from mimalloc built with its
// AddressSanitizer tracking. HEAP=c reads one byte past a malloc'd block;
// HEAP=kairo reads a Kairo array's block after the array is dropped, which
// mimalloc poisoned at the free, so ASan reports use-after-poison. Neither
// set: the program runs clean to its end. --heaplib=libc keeps the same
// tracking for Kairo's blocks. The tracking needs compiler-rt's
// sanitizer/asan_interface.h in the resource dir holding %sanitizer_rt
// (its ../../include), which every host layout lit.local.cfg searches has.

ffi "c" import "stdlib.h"

fn c_heap() -> u8 {
    var p: unsafe *u8 = &null
    unsafe {
        p = malloc(16) as unsafe *u8
    }

    var v: u8 = 0
    unsafe {
        v = *(p + 16usize)
    }

    unsafe {
        free(p as unsafe *void)
    }

    return v
}

// The array's block, freed when the array is dropped on return.
fn grab() -> unsafe *u8 {
    var v: [u8]
    for var i = 0; i < 16; i += 1 {
        v.push(i as u8)
    }

    var p: unsafe *u8 = &null
    unsafe {
        p = v.data() as unsafe *u8
    }

    return p
}

fn kairo_heap() -> u8 {
    var unsafe *p    = grab()
    var        x: u8 = 0
    unsafe {
        x = *p
    }

    return x
}

fn main() -> i32 {
    // The first byte of $HEAP: 0 when unset, 99 ('c') or 107 ('k').
    var mode: u8 = 0
    unsafe {
        var unsafe *w = getenv("HEAP")
        if w != &null {
            mode = *w as u8
        }
    }

    if mode == 0 {
        var v: [u8]
        v.push(1)
        return v[0] - 1
    }

    var x: u8 = 0
    if mode == 99 {
        x = c_heap()
    } else {
        x = kairo_heap()
    }

    return x - x
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe %t.libc.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe

// RUN: env HEAP=c ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/c.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s --check-prefix=CHEAP < %t.d/c.txt
// CHEAP: ERROR: AddressSanitizer: heap-buffer-overflow
// CHEAP: READ of size 1
// CHEAP: 0 bytes after 16-byte region

// RUN: env HEAP=kairo ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/k.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s --check-prefix=KHEAP < %t.d/k.txt
// KHEAP: ERROR: AddressSanitizer: use-after-poison
// KHEAP: READ of size 1

// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.libc.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.libc.exe
// RUN: env HEAP=kairo ASAN_OPTIONS=detect_leaks=0 %t.libc.exe > %t.d/kl.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s --check-prefix=KHEAP < %t.d/kl.txt
