// A `typeof` comparison in a `requires` clause (requires.mdx "Compile-Time
// Expressions") is decided like any other predicate: a clause false for the
// arguments is SC300E at the use, or SC153E for a member, naming the
// conjunct. The operand is an expression or a type, the other side a type or
// another `typeof`.

fn <T> is_type(x: T) -> i32 requires typeof T == i32 { return 1 }

fn <T> is_value(x: T) -> i32 requires typeof x != f64 { return 1 }

fn <T> both(x: T) -> i32 requires typeof T == typeof i32 { return 1 }

fn <T> grouped(x: T) -> i32 requires (typeof T == typeof(i32)) || typeof(T) == bool { return 1 }

fn <T, U> pair(x: T, y: U) -> i32 requires typeof T == typeof U { return 1 }

struct <T> Only requires typeof T == i32 { var v: i32 }

class <T> Box {
    var v: T

    fn Box(self, v: T) { self.v = v }
    fn only(self) -> i32 requires typeof T == i32 { return 3 }
}

fn main() -> i32 {
    var a = is_type(1) + is_value(1) + both(1) + grouped(1) + grouped(true) + pair(1, 2)
    var b = is_type(2.5)
    var c = is_value(2.5)
    var d = both(2.5)
    var e = grouped(2.5)
    var f = pair(1, 2.5)
    var g = Only<i64> { v: 1 }
    var h = Only<i32> { v: 1 }
    var i = Box<i32>(1).only()
    var j = Box<i64>(1).only()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: requires_typeof_reject.k:28:13: error [SC300E]: 'is_type<f64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:7:38: note [SC300N]: this is false for T = f64
// CHECK-DAG: requires_typeof_reject.k:29:13: error [SC300E]: 'is_value<f64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:30:13: error [SC300E]: 'both<f64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:31:13: error [SC300E]: 'grouped<f64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:32:13: error [SC300E]: 'pair<i32, f64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:33:13: error [SC300E]: 'Only<i64>' cannot be used: its 'requires' clause does not hold
// CHECK-DAG: requires_typeof_reject.k:36:{{[0-9]+}}: error [SC153E]: {{.*}}only{{.*}}: its 'requires' clause does not hold
