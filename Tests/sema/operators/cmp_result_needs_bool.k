// A comparison whose declared operator returns something other than bool is
// that type, so where a bool is read (a condition, `&&`, `||`, `!`, a
// constant pattern's test) it is the usual error, with a note at the
// operator.

struct Proxy {
    var tag: i32
}

struct P {
    var v: i32
    fn op == (self, o: P) -> Proxy { return Proxy { tag: 1 } }
    fn op < (self, o: P) -> Proxy { return Proxy { tag: 2 } }
}

eval P1: P = P { v: 1 };

fn f(a: P, b: P, c: bool) -> i32 {
    if a == b { return 1 }
    while a < b { break }
    var x = (a == b) && c
    var y = c || a < b
    var z = !(a == b)
    var e = if a == b => 1 else => 2
    match a {
        case P1 { return 3; }
        default { return 0; }
    }
}

fn main() -> i32 { return f(P { v: 1 }, P { v: 2 }, true) }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-NOT: SC055E
// CHECK: cmp_result_needs_bool.k:19:8: error [SC084E]: the 'if' condition must be 'bool', not 'Proxy'
// CHECK: cmp_result_needs_bool.k:12:5: note [I900N]: 'op ==' is declared here returning 'Proxy'; a comparison is a 'bool' only when its operator returns one
// CHECK: cmp_result_needs_bool.k:20:11: error [SC084E]: the 'while' condition must be 'bool', not 'Proxy'
// CHECK: cmp_result_needs_bool.k:13:5: note [I900N]: 'op <' is declared here returning 'Proxy'
// CHECK: cmp_result_needs_bool.k:21:14: error [SC067E]: logical operators require 'bool' operands
// CHECK: cmp_result_needs_bool.k:12:5: note [I900N]: 'op ==' is declared here returning 'Proxy'
// CHECK: cmp_result_needs_bool.k:22:13: error [SC067E]: logical operators require 'bool' operands
// CHECK: cmp_result_needs_bool.k:13:5: note [I900N]: 'op <' is declared here returning 'Proxy'
// CHECK: cmp_result_needs_bool.k:23:13: error [SC067E]: '!' requires a 'bool' operand, not 'Proxy'
// CHECK: cmp_result_needs_bool.k:12:5: note [I900N]: 'op ==' is declared here returning 'Proxy'
// CHECK: cmp_result_needs_bool.k:24:16: error [SC084E]: the 'if' condition must be 'bool', not 'Proxy'
// CHECK: cmp_result_needs_bool.k:12:5: note [I900N]: 'op ==' is declared here returning 'Proxy'
// CHECK: cmp_result_needs_bool.k:26:14: error [SC084E]: a constant pattern's '==' must be 'bool', not 'Proxy'
// CHECK: cmp_result_needs_bool.k:12:5: note [I900N]: 'op ==' is declared here returning 'Proxy'
