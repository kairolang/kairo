// Constants in braces of a generic body that the field of the specialization
// serving the instance does not take: each literal has to fit the type of the
// field, as in braces of the concrete type.

struct <T> Small { var v: T; var k: i64 = 0 }
struct <T> Small<*T> { var v: *T; var k: i8 = 0 }

struct <T> Wide { var v: T; var k: f64 = 0.0 }
struct <T> Wide<*T> { var v: *T; var k: f32 = 0.0 }

struct <T> Half { var v: T; var k: f64 = 0.0 }
struct <T> Half<*T> { var v: *T; var k: f16 = 0.0 }

fn <T> less(t: T) -> Small<T> {
    return Small<T> { v: t, k: 300 - 200 }
}

fn <T> over(t: T) -> Small<T> {
    return Small<T> { v: t, k: 300 / 3 }
}

fn <T> sum(t: T) -> Small<T> {
    return Small<T> { v: t, k: 100 + 27 }
}

// a fraction that is an infinity there
fn <T> huge(t: T) -> Wide<T> {
    return Wide<T> { v: t, k: 1e40 }
}

fn <T> either(t: T, n: i32) -> Wide<T> {
    return Wide<T> { v: t, k: if (n > 1) => 0.1 else => -1e40 }
}

fn <T> half(t: T) -> Half<T> {
    return Half<T> { v: t, k: 16777217.0 }
}

fn <T> tenth(t: T) -> Half<T> {
    return Half<T> { v: t, k: 0.1 }
}

// a shift's count is below the width, and its result wraps
fn <T> past(t: T) -> Small<T> {
    return Small<T> { v: t, k: 1 << 8 }
}

fn <T> top(t: T) -> Small<T> {
    return Small<T> { v: t, k: 1 << 7 }
}

fn main() -> i32 {
    var y: i32 = 3
    less(1)
    over(1)
    huge(1)
    either(1, 2)
    half(1)
    past(1)
    sum(&y)
    tenth(&y)
    top(&y)
    less(&y)
    over(&y)
    huge(&y)
    either(&y, 2)
    half(&y)
    past(&y)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:63:5: error [SC028E]: field 'k' of 'Small<*i32>' is a 'i8', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:64:5: error [SC028E]: field 'k' of 'Small<*i32>' is a 'i8', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:65:5: error [SC028E]: field 'k' of 'Wide<*i32>' is a 'f32', and the braces give it a 'f64'
// CHECK-NOT: error
// CHECK: k:66:5: error [SC028E]: field 'k' of 'Wide<*i32>' is a 'f32', and the braces give it a 'f64'
// CHECK-NOT: error
// CHECK: k:67:5: error [SC028E]: field 'k' of 'Half<*i32>' is a 'f16', and the braces give it a 'f64'
// CHECK-NOT: error
// CHECK: k:68:5: error [SC028E]: field 'k' of 'Small<*i32>' is a 'i8', and the braces give it a 'i64'
// CHECK-NOT: error
