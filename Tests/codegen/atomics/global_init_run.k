// An atomic global whose value is computed when the program starts, and one an
// imported module declares (inputs/globals/shared.k), read and updated here: the
// second build takes the module from its cached interface.

import shared
import std::io::println

fn start() -> i64 {
    return 6
}

var own: atomic i64 = start() + 1

fn main() -> i32 {
    own += 1
    shared::total += 2
    shared::marks[1] += 5
    println(
        f"{own} {shared::total} {shared::read_total()} {shared::marks[0]} {shared::marks[1]}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.2.exe %t.3.exe
// RUN: %kairo %s -I %S/inputs/globals -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -I %S/inputs/globals -o %t.2.exe --cache-dir %t.d
// RUN: %t.2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -I %S/inputs/globals -o %t.3.exe --no-cache
// RUN: %t.3.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 8 42 42 1 7
// RUN: %kairo %s -I %S/inputs/globals --print-ir-no-deps --cache-dir %t.d | %FileCheck %s --check-prefix=CXX \
// RUN:   -DI64=%if host-darwin || host-windows %{"signed long long"%} %else %{"signed long"%}
// CXX: __kairo_atomic<[[I64]]> own
