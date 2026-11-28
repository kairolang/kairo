// A read past the end of a Kairo stack array, built with -fsanitize-address,
// stops at run time with AddressSanitizer's report. Without the flag the same
// program runs to its end. --heaplib=libc: under the default heap mimalloc
// replaces malloc in the executable and the instrumented program crashes
// before main.

fn read_at(p: unsafe *i32, i: usize) -> i32 {
    var v: i32 = 0
    unsafe { v = *(p + i) }
    return v
}

fn main() -> i32 {
    var arr: [i32; 4] = [0, 1, 2, 3]
    var p: unsafe *i32 = &null
    unsafe { p = &arr[0] as unsafe *i32 }
    var v = read_at(p, 5)
    return v - v
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe %t.plain.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/out.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK: ERROR: AddressSanitizer: stack-buffer-overflow
// CHECK: READ of size 4

// RUN: %kairo %s --target=x86_64-linux-gnu -o %t.plain.exe --cache-dir %t.d/k
// RUN: %t.plain.exe
