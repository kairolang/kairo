// A `[T;]` passed where a generic callee takes `[const T;]` is the const
// view of the same elements, as it is for a concrete callee: a free generic
// with its argument written, and the static `[T]::from_slice` of a generic
// class. C++ has no conversion between two Slice instances and
// deduces no template argument through one, so the view is spelled through
// the call's instance.

import std::io

fn <T> count(s: [const T;]) -> usize {
    return s.size()
}

fn <T> head(s: [const T;]) -> T {
    return s[0]
}

fn concrete(s: [const u64;]) -> usize {
    return s.size()
}

fn main() {
    var v: [u64] = [1, 2, 3]
    var s: [u64;] = v
    io::println(f"concrete {concrete(s)}")
    io::println(f"written {count<u64>(s)} {head<u64>(s)}")
    var w = [u64]::from_slice(s)
    w.push(4)
    io::println(f"from_slice {w.size()} {w[3]} {s.size()}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      concrete 3
// CHECK-NEXT: written 3 1
// CHECK-NEXT: from_slice 4 4 3
