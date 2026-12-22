// Two exported headers answer the same for a moved-from zero-sized field in
// either include order: the one that has no zero-sized helper does not stop
// the other from saying which wrappers need no destructor.

import a
import z

fn main() -> i32 {
    return a::take_a(a::A(3)) + z::sink(z::Z()) + z::sink(z::Hold<z::Z>(1)) - 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -I %S/inputs/dm_zst_headers --emit-headers=%t.d/h -o %t.d/m.exe
// RUN: %t.d/m.exe
// RUN: %kcc %S/inputs/dm_zst_headers/z_first.cpp -std=c++20 -I %t.d/h -fsyntax-only
// RUN: %kcc %S/inputs/dm_zst_headers/a_first.cpp -std=c++20 -I %t.d/h -fsyntax-only
