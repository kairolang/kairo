// Overloads of one name, two declared by one macro invocation and one
// written out. The two at the invocation share a position, so the Sema
// agreement check tells them apart by their rank among every function of
// that name, the written one included. A call clang bound to the macro
// sibling of the overload Kairo chose is reported like any other.
//
// The hidden --test-sema-agreement-swap=pick:pick tells the check that
// Kairo bound every call of `pick` to the first `pick` in its scope,
// `pick(x: bool)`: `pick(2)` then disagrees with a sibling at the same
// position and `pick(s)` with a function written elsewhere.

import std::io::println

macro over!(n) {
    fn n(x: bool) -> i32 { return 1 }
    fn n(x: i32) -> i32 { return 2 }
}

over!(pick)

fn pick(x: string) -> i32 { return 3 }

fn main() -> i32 {
    var s = "s"
    println(f"{pick(true)} {pick(2)} {pick(s)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang

// Bound as written: every call agrees.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=AGREES --allow-empty
// AGREES-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines

// Swapped: both calls that left `pick(x: bool)` are findings; the overloads
// differ in type, so neither is repaired and the program prints the same.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=pick:pick 2>&1 | %FileCheck %s --check-prefix=SWAP --implicit-check-not=I012W
// SWAP-DAG: macro_sibling_mixed.k:25:29: warning [I012W]: internal: clang resolved this call to '{{.*}}pick(int)', but Kairo's Sema chose 'pick'
// SWAP-DAG: macro_sibling_mixed.k:25:39: warning [I012W]: internal: clang resolved this call to '{{.*}}pick({{.*}}string)', but Kairo's Sema chose 'pick'
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 1 2 3
