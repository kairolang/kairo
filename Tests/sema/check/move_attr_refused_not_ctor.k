// `@move` on a static function or on a method that is not the record's
// constructor is SC143E and never counts as a transfer constructor: no
// SC057E for two of them, nor for one beside the real `@move` constructor.

class Two {
    var x: i32
    @move static fn mk() -> i32 { return 1 }
    @move static fn mk2() -> i32 { return 2 }
}

class Beside {
    var x: i32
    @move fn Beside(self, other: Self) {}
    @move static fn mk() -> i32 { return 1 }
}

class Method {
    var x: i32
    @move fn m(self) {}
    @move fn n(self) {}
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG:      move_attr_refused_not_ctor.k:7:5: error [SC143E]: '@move' applies only to a copy or move constructor
// DIAG:      move_attr_refused_not_ctor.k:8:5: error [SC143E]: '@move' applies only to a copy or move constructor
// DIAG:      move_attr_refused_not_ctor.k:14:5: error [SC143E]: '@move' applies only to a copy or move constructor
// DIAG:      move_attr_refused_not_ctor.k:19:5: error [SC143E]: '@move' applies only to a copy or move constructor
// DIAG:      move_attr_refused_not_ctor.k:20:5: error [SC143E]: '@move' applies only to a copy or move constructor
