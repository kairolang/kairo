// A field of a generic struct's instance is asked for its text as a field of a
// plain struct is: one whose `repr` does not fit `Repr` is an error at the hole
// that prints the struct, by itself and as a container's element.

import std::io::println

class Mut {
    pub var n: i32 = 0

    pub fn repr(self) -> string {
        return "mut"
    }
}

class Hidden {
    pub var n: i32 = 0

    fn repr(const self) -> string {
        return "hidden"
    }
}

class Err {
    pub var n: i32 = 0

    pub fn repr(const self) panic -> string {
        panic "no text"
    }
}

struct <T> Holder { var v: T }

fn main() -> i32 {
    var m: [Holder<Mut>]
    var h: [Holder<Hidden>]
    var e: [Holder<Err>]
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC162E]: {{.*}}'Mut'
    println(f"{m}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC162E]: {{.*}}'Hidden'
    println(f"{h}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: {{.*}}'Err'
    println(f"{e}")
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC162E]: {{.*}}'Hidden'
    println(f"{Holder<Hidden> { v: Hidden() }}")
    println(f"{m.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
