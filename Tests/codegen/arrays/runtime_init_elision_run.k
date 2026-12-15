// A fixed or runtime array that a `for i in 0..a.size()` loop fills right
// after its declaration skips the default zero fill; one the loop may not
// fill completely, or reads while filling, keeps it.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

@no_inline
fn fill_fixed() -> i64 {
    var a: [i32; 1024]
    for i in 0..a.size() {
        a[i] = (i * 2) as i32
    }

    return a[1023] as i64
}

@no_inline
fn fill_runtime(n: usize) -> u64 {
    var b: [u64; n]
    for i in 0..b.size() {
        b[i] = i as u64 + 1
    }

    var s: u64 = 0
    for x in b {
        s += x
    }

    return s
}

@no_inline
fn keep_skip(n: usize) -> u64 {
    var c: [u64; n]
    for i in 0..c.size() {
        if i == 3 {
            continue
        }

        c[i] = 9
    }

    return c[3]
}

@no_inline
fn keep_read() -> i32 {
    var d: [i32; 8]
    for i in 0..d.size() {
        d[i] = d[0] + 1
    }

    return d[7]
}

fn main() -> i32 {
    io::println(f"{fill_fixed()} {fill_runtime(len_of(100))} {fill_runtime(len_of(1 << 20))}")
    io::println(f"{keep_skip(len_of(5))} {keep_read()}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -rf %t && mkdir -p %t && cd %t && %kairo %s -O1 --emit llvm-ir -o %t/out.ll
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t/out.ll
// CHECK: 2046 5050 549756338176
// CHECK-NEXT: 0 2
// IR-LABEL: define {{.*}}10fill_fixedEv(
// IR-NOT:   llvm.memset
// IR-LABEL: define {{.*}}12fill_runtimeEm(
// IR-NOT:   llvm.memset
// IR-LABEL: define {{.*}}9keep_skipEm(
// IR:       llvm.memset
