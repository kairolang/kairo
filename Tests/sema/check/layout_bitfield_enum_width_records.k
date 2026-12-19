// A plain enum's @fieldwidth width is checked in every record that takes the
// attribute: a generic record, a class with a base and a class with a virtual
// method, as well as a plain struct. The values come from the enum, whether
// written as literals or through an eval constant.

eval const FAR: u32 = 40

enum Eight { A, B, C, D, E, F, G, H }

enum Far6 { Near = 1, Far = FAR }

enum Wide derives i64 { Lo = 1, Hi = 9223372036854775807 }

struct <T> Gen {
    @fieldwidth(2) var e: Eight
    var              n: u32
}

class Base {
    var x: u32
}

class Derived derives Base {
    @fieldwidth(2) var e: Eight
}

class Virt {
    @fieldwidth(2) var e: Eight

    virtual fn f(self) { }
}

struct Eval {
    @fieldwidth(5) var  f: Far6
    @fieldwidth(63) var w: Wide
}

struct Good {
    @fieldwidth(3) var  e: Eight
    @fieldwidth(6) var  f: Far6
    @fieldwidth(64) var w: Wide
}

class GoodDerived derives Base {
    @fieldwidth(3) var e: Eight
}

class GoodVirt {
    @fieldwidth(3) var e: Eight

    virtual fn f(self) { }
}

struct <T> GoodGen {
    @fieldwidth(3) var e: Eight
    var              n: u32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_enum_width_records.k:15:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Eight': 'E' is 4, which needs 3 bits
// CHECK: layout_bitfield_enum_width_records.k:24:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Eight': 'E' is 4, which needs 3 bits
// CHECK: layout_bitfield_enum_width_records.k:28:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Eight': 'E' is 4, which needs 3 bits
// CHECK: layout_bitfield_enum_width_records.k:34:17: error [SC144E]: '@fieldwidth(5)' cannot hold every value of 'Far6': 'Far' is 40, which needs 6 bits
// CHECK: layout_bitfield_enum_width_records.k:35:17: error [SC144E]: '@fieldwidth(63)' cannot hold every value of 'Wide': 'Hi' is 9223372036854775807, which needs 64 bits
