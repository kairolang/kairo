// A generic body's f-string hole on a value whose repr() or op as to string
// takes a mutable self is an error at the instance, as the concrete hole is
// SC162E: the record's own repr, an extension's repr, and an op as.
// The address form is never the fallback.

import std::io::println

class OwnRepr {
    pub var v: i32 = 0

    fn repr(self) -> string = "own"
}

class ExtRepr {
    pub var v: i32 = 0
}

extend ExtRepr {
    pub fn repr(self) -> string = "ext"
}

class MutConv {
    pub var v: i32 = 0

    pub fn op as(self) -> string = "conv"
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    const a = OwnRepr()
    const b = ExtRepr()
    const c = MutConv()
    println(show(a))
    println(show(b))
    println(show(c))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: CL001E
// CHECK-COUNT-2: error [SC162E]: '{{.*}}Repr' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK: error [SC162E]: 'MutConv' does not conform to 'ToString': no member 'op as' with the requirement's signature
// CHECK-NOT: CL001E
