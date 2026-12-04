// XFAIL: *
//
// Compiler defect: a member template of an imported class template
// (`Holder<T>::sort_key<K>`) instantiated here reaches a row of a generic
// extension conformance (`extend <T, K impl Ord> KeyLess<T, K> impl
// Less<T>`), but this unit is not given that extension's witness
// specialization, so the call falls back to the primary witness and is
// rejected by its constraint (CL001E "no matching function for call to
// 'sort3'"). A free function reaching the same row admits it, which would
// hide the defect, so this unit calls only the member; the member works when
// everything is in one module.

import keysort::*
import std::io

fn neg(a: *const i64) -> i64 {
    return -*a
}

fn main() {
    var w: [i64]  = [1, 3, 2]
    var t: [i64;] = w
    var h         = Holder<i64>(t)
    h.sort_key(neg)
    io::println(f"member {w[0]} {w[1]} {w[2]}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: member 3 2 1
