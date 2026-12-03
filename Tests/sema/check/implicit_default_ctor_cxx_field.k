// A class that declares no constructor needs a default for every field with
// no initializer, whether the implicit default constructor or braces build
// it. A field of a C++ type with no usable default constructor is an error
// at the class, naming the field; a binding with no initializer, a
// `Holder()` call and a brace initializer of it are no second error.

ffi "c++" import "../../codegen/ctor_cxx_field_no_default.h";

class Holder {
    pub var a: NoDef
    pub var k: i32 = 0
}

fn bad() -> i32 {
    var h: Holder
    var g = Holder()
    return h.k + g.k
}

fn main() -> i32 {
    var i = Holder{a: NoDef(5), k: 2}
    return if (i.a.n + i.k == 7) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: implicit_default_ctor_cxx_field.k:9:7: error [SC371E]: 'Holder' declares no constructor, so field 'a' needs a default, and 'NoDef' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{10:21-10:21}:" = ..."
// CHECK-NEXT: implicit_default_ctor_cxx_field.k:10:9: note [SC371N]: 'a' is declared here without an initializer; give it an initializer, or declare a constructor of 'Holder' that sets it
