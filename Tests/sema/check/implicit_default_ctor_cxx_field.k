// A class that declares no constructor has the implicit default one only
// when every field can be built from nothing. A field of a C++ type with no
// usable default constructor leaves it with none: a binding with no
// initializer and a `Holder()` call are errors at the use, naming the field,
// and the class is still built by a brace initializer.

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
// CHECK: implicit_default_ctor_cxx_field.k:15:5: error [SC179E]: 'h' is declared without an initializer, and 'Holder' has no default constructor: the implicit one cannot build field 'a', which has no initializer ('NoDef' has no default constructor)
// CHECK: implicit_default_ctor_cxx_field.k:16:13: error [SC250E]: 'Holder()' cannot be called: 'Holder' has no default constructor: the implicit one cannot build field 'a', which has no initializer ('NoDef' has no default constructor)

