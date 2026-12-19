// A three-stage pipeline of generators (a source, a map, a filter whose
// `yield` sits under an `if`) read by a `for` loop takes the push form at
// every stage: each `for` over a visible generator, the ones inside the
// push forms included, calls the next stage's form with its body. At -O2
// the loop is the source's own loop: no coroutine frame, no allocation,
// no indirect resume. (An intrinsic such as llvm.assume may remain.)

import std::io::println

fn upto(n: i64) -> yield i64 {
    for var i: i64 = 0; i < n; i += 1 {
        yield i
    }
}

fn squares(n: i64) -> yield i64 {
    for v in upto(n) {
        var s = v * v % 1000003
        yield s
    }
}

fn evens(n: i64) -> yield i64 {
    for v in squares(n) {
        if v % 2 == 0 {
            yield v
        }
    }
}

@no_inline fn total(n: i64) -> i64 {
    var sum: i64 = 0
    for v in evens(n) {
        sum += v
    }

    return sum
}

@no_inline fn first_above(n: i64, limit: i64) -> i64 {
    for v in evens(n) {
        if v > limit {
            return v
        }
    }

    return -1
}

fn main() -> i32 {
    println(f"total: {total(10)} {total(1000)} {total(0)}")
    println(f"first: {first_above(1000, 50)} {first_above(5, 50)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT:      total: 120 166167000 0
// OUT-NEXT: first: 64 -1

// RUN: rm -rf %t.ll.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ll.d
// RUN: %FileCheck %s --check-prefix=IR < %t.ll.d/push_form_nested_pipeline_ir.ll
// IR-LABEL: define {{.*}}5total{{.*}}(
// IR-NOT: call {{[^@]*}}%
// IR-NOT: call {{.*}}@_Z
// IR-NOT: coro
// IR: ret i64
// IR-LABEL: define {{.*}}11first_above{{.*}}(
// IR-NOT: call {{[^@]*}}%
// IR-NOT: call {{.*}}@_Z
// IR-NOT: coro
// IR: ret i64
