// The name of a type (or of a module, or an overloaded function) is no
// condition: SC094E wherever a `bool` is read, as for an operand of `&&` or
// `!`. No `()` fix-it on a condition, since `Own()` is no `bool` either.
import std

class Own { }
enum E { A }
type Alias = i32
fn two(x: i32) -> bool { return true }
fn two(x: u8) -> bool { return true }

fn f(n: i32) -> i32 {
    if Own { return 1 }
    if (Own) { return 1 }
    if n == 1 { return 1 } else if Own { return 2 }
    while Own { return 1 }
    assert Own
    var t = if Own => 1 else => 2
    var b = Own && true
    var c = !Own
    if E { return 1 }
    if Alias { return 1 }
    if std { return 1 }
    if two { return 1 }
    return 2
}

fn <T> g(x: T) -> i32 {
    if T { return 1 }
    while T { return 1 }
    assert T
    return 2
}

fn main() -> i32 { return f(1) + g(1) }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: type_as_condition.k:13:8: error [SC094E]: 'Own' is a type, not a value
// CHECK-NOT: "()"
// CHECK: :14:{{[89]}}: error [SC094E]:
// CHECK: :15:36: error [SC094E]: 'Own' is a type, not a value
// CHECK: :16:11: error [SC094E]: 'Own' is a type, not a value
// CHECK: :17:12: error [SC094E]: 'Own' is a type, not a value
// CHECK: :18:16: error [SC094E]: 'Own' is a type, not a value
// CHECK: :19:13: error [SC094E]: 'Own' is a type, not a value
// CHECK: :20:14: error [SC094E]: 'Own' is a type, not a value
// CHECK: :21:8: error [SC094E]: 'E' is a type, not a value
// CHECK: :22:8: error [SC094E]: 'Alias' is a type, not a value
// CHECK: :23:8: error [SC094E]: 'std' is a module, not a value
// CHECK: :24:8: error [SC094E]: 'two' names an overloaded function, not a value; call it
// CHECK: :29:8: error [SC094E]: 'T' is a type, not a value
// CHECK: :30:11: error [SC094E]: 'T' is a type, not a value
// CHECK: :31:12: error [SC094E]: 'T' is a type, not a value
