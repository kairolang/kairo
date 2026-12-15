// A member template of an imported class template
// (`Holder<T>::sort_key<K>`) instantiated here reaches a row of a generic
// extension conformance (`extend <T, K impl Ord> KeyLess<T, K> impl
// Less<T>`): this unit writes that extension's witness specialization. A free
// function reaching the same row admits it by itself, so this unit calls only
// the member.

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
