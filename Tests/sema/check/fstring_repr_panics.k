// A hole asks its value's type for `Repr` or `ToString`, whose functions do not
// panic, so a `repr` or an `op as` that may panic is an error where a hole
// prints it: the value alone, a container's element, a struct's field, and the
// value of a generic instance, reported where the instance is used. One marked
// `panic` that never panics meets the interface.

import std::io::println

class Err {
    pub var n: i32 = 0

    pub fn repr(const self) panic -> string {
        panic "no text"
    }
}

class As {
    pub var n: i32 = 0

    pub fn op as (const self) panic -> string {
        panic "no text"
    }
}

class Quiet {
    pub var n: i32 = 0

    pub fn repr(const self) panic -> string {
        return "quiet"
    }
}

struct Holder {
    var e: Err
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var l: [Err]
    var q: [Quiet]
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'Err' does not meet 'Repr' here: 'string' is not in the panic set of 'Repr::repr', which 'Err::repr' implements
    println(f"{Err()}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'Err' does not meet 'Repr' here
    println(f"{l}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'Err' does not meet 'Repr' here
    println(f"{Holder { e: Err() }}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'As' does not meet 'ToString' here
    println(f"{As()}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'Err' does not meet 'Repr' here
    println(show(Err()))
    println(f"{Quiet()}{q}{show(Quiet())}")
    println(f"{l.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
