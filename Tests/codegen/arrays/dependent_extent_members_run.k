// A fixed array whose length depends on a generic parameter has the slice
// members in the generic body, bound for each instance: an eval call over
// a type parameter (`[T; sized<T>()]`), an eval call over a value parameter
// (`[i32; plus_one(N)]`) and a plain value parameter (`[i32; N]`).
//
// XFAIL: *
// Members on an array whose extent depends on a generic parameter are not
// bound in a generic body. Today: I003E "EmitIR: unbound callee reached
// codegen" at the member call, for each of the three. When it XPASSes,
// delete the XFAIL line; the run below is already the real assertion.

import std::io

eval fn <T> sized() -> usize {
    return 3
}

eval fn plus_one(n: usize) -> usize {
    return n + 1
}

fn <T> type_param_count(v: T) -> usize {
    var a: [T; sized<T>()] = [v, v, v]
    return a.size()
}

fn <eval N: usize> value_param_call_count() -> usize {
    var a: [i32; plus_one(N)] = [1, 2, 3]
    return a.size()
}

fn <eval N: usize> value_param_first() -> i32 {
    var a: [i32; N] = [1, 2, 3]
    a.reverse()
    return a[0]
}

fn main() -> i32 {
    io::println(f"type {type_param_count(1)}")
    io::println(f"call {value_param_call_count<2>()}")
    io::println(f"plain {value_param_first<3>()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      type 3
// CHECK-NEXT: call 3
// CHECK-NEXT: plain 3
