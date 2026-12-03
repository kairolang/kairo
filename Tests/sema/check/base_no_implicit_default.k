// A class that declares no constructor has only the implicit one, which
// builds each base from nothing. A base that cannot be built that way is an
// error at the class (SC181E): one whose constructors all take arguments,
// and one that declares none whose own implicit one cannot exist (a const
// field with no initializer). The class is the one place it is reported: a
// `var d: D` or `D()` of it is no second error, and neither is a class
// deriving it. A record with a const field is still an error where it is
// built from nothing, since braces can give the field its value.

class Arg {
    pub var n: i32
    fn Arg(self, n: i32) { self.n = n }
}

class Konst { const k: i32 }

class D derives Arg { }
class E derives Konst { }
class F derives D { }
class G derives E {
    fn G(self) { }
}

class Fine { pub var n: i32 = 1 }
class H derives Fine { }

fn main() -> i32 {
    var d: D
    var e: E
    var f: F
    var g = D()
    var h = E()
    var i: H
    var j = H()
    var k: Konst
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: base_no_implicit_default.k:17:7: error [SC181E]: 'D' has no constructor, so nothing initializes its base 'Arg', and 'Arg' has no default constructor
// CHECK: base_no_implicit_default.k:17:17: note [SC181N]: 'Arg' is a base here; declare a constructor whose first statement calls one of its own: 'Arg::Arg(self, ...)'
// CHECK: base_no_implicit_default.k:18:7: error [SC181E]: 'E' has no constructor, so nothing initializes its base 'Konst', and 'Konst' has no default constructor: the implicit one cannot give const field 'k' a value, and it has no initializer
// CHECK: base_no_implicit_default.k:18:17: note [SC181N]: 'Konst' is a base here and declares no constructor to call; give it one, or make its implicit one possible
// CHECK: base_no_implicit_default.k:35:5: error [SC179E]: 'k' is declared without an initializer, and 'Konst' has no default constructor: the implicit one cannot give const field 'k' a value, and it has no initializer; Kairo has no uninitialized variables
