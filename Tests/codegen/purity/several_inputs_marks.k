// -finfer-purity marks a function of the program where every header is known.
// An input is compiled before the next one's headers are read, so with several
// the flag adds no mark and takes none: the library's functions keep theirs and
// the program's have none, as in a run without it.

import std::io::println

pub fn next(x: i32) -> i32 {
    return x ^ 1
}

fn main() -> i32 {
    println(f"{next(2)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s -finfer-purity --print-ir-no-deps 2>&1 | %FileCheck %s --check-prefix=ONE
// ONE: ((const)) signed int next(
// RUN: %kairo %s %S/inputs/bit_operation_later.k --print-ir-no-deps > %t.without 2>&1
// RUN: %kairo %s %S/inputs/bit_operation_later.k -finfer-purity --print-ir-no-deps > %t.with 2>&1
// RUN: grep -E "[(][(](const|pure)[)][)]" %t.without | sort > %t.without.marks
// RUN: grep -E "[(][(](const|pure)[)][)]" %t.with | sort > %t.with.marks
// RUN: diff %t.without.marks %t.with.marks
// RUN: %FileCheck %s --check-prefix=SEVERAL --input-file=%t.with --implicit-check-not="error [" --implicit-check-not="((const)) signed int next("
// SEVERAL: __attribute((pure)) bool eq_bytes_(
// SEVERAL: signed int main(
