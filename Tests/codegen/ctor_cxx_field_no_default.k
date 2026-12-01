// A field of a C++ type with no usable default constructor (none declared,
// or the one declared deleted) is built by the constructor's first whole
// write, as a Kairo record with no default is: statements before it run
// first, and later writes are assignments. A C++ type whose constructor
// template may take no arguments has a default, which clang decides, and
// so does an aggregate whose implicit default constructor clang deletes
// (a const member): it is still built from `{}`.

ffi "c++" import "ctor_cxx_field_no_default.h";

class Holder {
    pub var k: i32 = 0
    pub var a: NoDef
    pub var d: DelDef
    pub var t: AnyCtor
    fn Holder(self, v: i32) {
        self.k = v
        self.a = NoDef(v + 1)
        self.d = DelDef(v + 2)
        self.a = NoDef(self.a.n * 10)
    }
}

fn main() -> i32 {
    var h = Holder(4)
    var any: AnyCtor
    var agg: Agg<const i32>
    // 50 + 6 + 4 + 5 + 5 + 7
    return if (h.a.n + h.d.n + h.k + h.t.n + any.n + agg.tag() == 77) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.e
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.e
// RUN: %t.o2.exe
