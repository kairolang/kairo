// A read past the end of a malloc'd block, built with -fsanitize-address and
// --heaplib=libc, stops with AddressSanitizer's heap report. --heaplib=libc
// leaves malloc to the C library, which the runtime intercepts; under the
// default heap, mimalloc defines malloc in the executable and the runtime
// never sees the block. Kairo's own allocations go through mimalloc either
// way and are not checked.

ffi "c" import "stdlib.h"

fn main() -> i32 {
    var p: unsafe *u8 = &null
    unsafe { p = malloc(16) as unsafe *u8 }
    var v: u8 = 0
    unsafe { v = *(p + 16usize) }
    unsafe { free(p as unsafe *void) }
    return v - v
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/out.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK: ERROR: AddressSanitizer: heap-buffer-overflow
// CHECK: READ of size 1
// CHECK: 0 bytes after 16-byte region
