// An untaken branch of an `eval if` in an interface body requires
// nothing: a conformer that has only the taken branches' members conforms,
// with no diagnostic, whether the condition folds before names are
// resolved or reads a type fact. The same holds through `derives` and for
// an interface imported from another file. An extension's untaken branch
// adds no member.

import self::inputs::eval_if_interface_shapes::shapes::Shape

interface Picky {
    fn id(self) -> i32
    eval if false {
        fn gone(self) -> i32
    } else {
        fn kept(self) -> i32
    }
}

interface Narrow {
    eval if sizeof(i64) == 4 {
        fn narrow(self) -> i32
    }
    fn plain(self) -> i32
}

interface Derived derives Picky {
    fn own(self) -> i32
}

class Fits impl Picky, Narrow {
    fn id(self) -> i32 { return 1 }
    fn kept(self) -> i32 { return 2 }
    fn plain(self) -> i32 { return 3 }
}

class FitsDerived impl Derived {
    fn id(self) -> i32 { return 1 }
    fn kept(self) -> i32 { return 2 }
    fn own(self) -> i32 { return 3 }
}

class Square impl Shape {
    fn area(self) -> i32 { return 4 }
    fn sides(self) -> i32 { return 4 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-NOT: error

// The imported interface's taken requirement is enforced in the importer.
// RUN: { %kairo %S/inputs/eval_if_interface_shapes/missing.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=XFILE --implicit-check-not="error ["
// XFILE: missing.k:3:21: error [SC162E]: 'Triangle' declares 'impl Shape' but does not conform to it: it has no 'sides' with the requirement's signature
// XFILE: shapes.k:4:9: note [I900N]: 'sides' is required here
