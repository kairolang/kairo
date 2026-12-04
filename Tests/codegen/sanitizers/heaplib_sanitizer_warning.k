// A sanitizer runtime provides malloc, free and operator new, so under one
// --heaplib=kairo cannot put them on mimalloc: the driver warns that the flag
// has no effect and goes on. No warning without the flag, with
// --heaplib=libc, or with --heaplib=kairo and no sanitizer.

fn main() -> i32 {
    var v: [u8]
    v.push(1)
    return v[0] - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -fsanitize-address --heaplib=kairo -c -o %t.d/a.o --cache-dir %t.d/k 2>&1 | %FileCheck %s --check-prefix=ASAN
// RUN: test -f %t.d/a.o
// ASAN: warning [U001W]: --heaplib=kairo has no effect with -fsanitize-address: the sanitizer's runtime provides malloc, free and operator new, and Kairo's own allocations stay on mimalloc

// RUN: %kairo %s -fsanitize-thread --heaplib=kairo -c -o %t.d/t.o --cache-dir %t.d/k 2>&1 | %FileCheck %s --check-prefix=TSAN
// TSAN: warning [U001W]: --heaplib=kairo has no effect with -fsanitize-thread:

// RUN: %kairo %s -fsanitize-address -c -o %t.d/n1.o --cache-dir %t.d/k 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s -fsanitize-address --heaplib=libc -c -o %t.d/n2.o --cache-dir %t.d/k 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --heaplib=kairo -c -o %t.d/n3.o --cache-dir %t.d/k 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: U001W
