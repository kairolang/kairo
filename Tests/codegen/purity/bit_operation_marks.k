// The library's bit operations are generic functions, and a function that calls
// one keeps the mark its body earns, in the library too. A specialization of one
// answers the calls of every file, those that do not import it included, and
// one for `usize` those with the fixed-width integer of its size. So no
// function that calls a specialized one has a mark. An input is compiled before
// the next one is parsed, so with several no caller of a bit operation has one.
// Without -finfer-purity the library's other functions keep theirs.

import self::inputs::bit_operations::*
import std::io::println

var made = 0

fn <> __builtin_popcount<u16>(x: u16) -> u32 {
    made += 1
    return 40
}

fn <> __builtin_rotl<usize>(x: usize, n: u32) -> usize {
    made += 1
    return 50
}

@no_inline
fn near(x: u16) -> i32 {
    return __builtin_popcount(x) as i32
}

fn main() -> i32 {
    ones(3)
    ones(3)
    near(3)
    near(3)
    println(f"{low(8)} {high(1)} {ones(3)} {near(3)} {made}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(ones|near)}}(" --implicit-check-not="{{const|pure}})) unsigned long {{([a-z_]+::)*}}turned("
// MARKS: ((const)) signed int {{([a-z_]+::)*}}low(
// MARKS: ((const)) signed int {{([a-z_]+::)*}}high(
// MARKS: signed int main(
// RUN: %kairo %s --print-ir 2>&1 | %FileCheck %s --check-prefix=LIB
// LIB-DAG: __attribute((const)) {{.*}} first_flag_(
// LIB-DAG: __attribute((pure)){{.*}} compare_rest_(
// RUN: rm -rf %t.c && mkdir -p %t.c
// RUN: (cd %t.c && %kairo %s %S/inputs/bit_operation_later.k -c --print-ir 2>&1) | %FileCheck %s --check-prefix=INPUTS --implicit-check-not="error [" --implicit-check-not="((const)) {{.*}} first_flag_(" --implicit-check-not="((pure)){{.*}} compare_rest_("
// INPUTS: __attribute((const)) {{.*}} drop_first_flag_(
// INPUTS: {{ }}first_flag_(
// INPUTS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: 3 7 40 40 6
