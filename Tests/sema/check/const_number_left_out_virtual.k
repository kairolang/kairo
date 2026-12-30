// Braces build a class with no virtual method in place, and a `const` number
// they leave out inside it is 0. A class with a virtual method, its own or a
// base's, is built by its constructor, which has no value for the number

class Plain { pub const n: i32 }
class Own {
    pub const n: i32
    pub virtual fn v(const self) -> i32 { return 1 }
}
class Root { pub virtual fn v(const self) -> i32 { return 1 } }
class Kid derives Root { pub const n: i32 }

struct A { const f: Plain  var x: i32 }
struct B { const f: Own  var x: i32 }
struct C { const f: Kid  var x: i32 }

fn main() -> i32 {
    var a = A { x: 1 }
    var b = B { x: 1 }
    // CHECK: const_number_left_out_virtual.k:[[@LINE-1]]:13: error [SC371E]: this initializer leaves out field 'f' of 'B', which then needs a default, and 'Own' has no default constructor: the implicit one cannot give const field 'n' a value, and it has no initializer
    var c = C { x: 1 }
    // CHECK: const_number_left_out_virtual.k:[[@LINE-1]]:13: error [SC371E]: this initializer leaves out field 'f' of 'C', which then needs a default, and 'Kid' has no default constructor: the implicit one cannot give const field 'n' a value, and it has no initializer
    return a.x + a.f.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
