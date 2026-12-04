// This file and odr_lib.k both import odr.hpp, so each TU defines its
// non-inline definitions, as two C++ files including it would: the link
// reports the duplicate between the two importers, and no other object
// defines them.

ffi "c++" import "odr.hpp"

import odr_lib

fn main() -> i32 {
    return odr_add(odr_lib::odr_sum(1, 1), odr_base)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --implicit-check-not=/builtin/
// CHECK:     duplicate symbol: odr_add(int, int)
// CHECK-DAG: two_importers.o
// CHECK-DAG: odr_lib.o
