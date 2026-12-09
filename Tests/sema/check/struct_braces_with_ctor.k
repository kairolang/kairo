// Braces build a struct field by field whatever constructors it declares
// (no SC088E), so a field the braces leave out takes its default, and one
// whose type has none is SC371E at the braces: a struct with a constructor
// is not held to that rule at its declaration. Braces on a class that
// declares a constructor stay SC088E. A struct with a constructor and an
// array field whose length is a value parameter is not compiled from
// braces yet (SC116E).

struct Flagged {
    var flag: bool
    var n:    i32 = 1

    fn Flagged(self) { self.flag = true }
}

class Cls {
    pub var a: i32 = 0

    fn Cls(self, a: i32) { self.a = a }
}

struct <eval N: usize> Buf {
    var a: [u8; N]

    fn Buf(self) { }
}

fn main() -> i32 {
    var a = Flagged { n: 2 }
    var b = Flagged { flag: false }
    var c = Cls { a: 1 }
    var d = Buf<4> { }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: struct_braces_with_ctor.k:29:13: error [SC371E]: this initializer leaves out field 'flag' of 'Flagged', which then needs a default, and 'bool' has no zero state
// CHECK: struct_braces_with_ctor.k:10:5: note [SC371N]: 'flag' is declared here without an initializer
// CHECK: struct_braces_with_ctor.k:31:13: error [SC088E]: 'Cls' declares a constructor, so it cannot be built with a brace initializer
// CHECK: struct_braces_with_ctor.k:19:5: note [I900N]: 'Cls' constructor declared here
// CHECK: struct_braces_with_ctor.k:32:13: error [SC116E]: braces on 'Buf', which declares a constructor and has an array field sized by a value parameter, are not yet supported
// CHECK: struct_braces_with_ctor.k:23:5: note [I900N]: the array field
