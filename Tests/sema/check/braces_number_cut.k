// The numbers of generic_braces_number_cut.k in braces of the concrete type.

struct <T> Ri64i32 { var v: T; var k: i64 = 0 }
struct <T> Ri64i32<*T> { var v: *T; var k: i32 = 0 }

struct <T> Ri32i8 { var v: T; var k: i32 = 0 }
struct <T> Ri32i8<*T> { var v: *T; var k: i8 = 0 }

struct <T> Ri32u64 { var v: T; var k: i32 = 0 }
struct <T> Ri32u64<*T> { var v: *T; var k: u64 = 0 }

struct <T> Ru64i64 { var v: T; var k: u64 = 0 }
struct <T> Ru64i64<*T> { var v: *T; var k: i64 = 0 }

struct <T> Ri32bool { var v: T; var k: i32 = 0 }
struct <T> Ri32bool<*T> { var v: *T; var k: bool = false }

struct <T> Rf64f32 { var v: T; var k: f64 = 0.0 }
struct <T> Rf64f32<*T> { var v: *T; var k: f32 = 0.0 }

struct <T> Ri32f32 { var v: T; var k: i32 = 0 }
struct <T> Ri32f32<*T> { var v: *T; var k: f32 = 0.0 }

struct <T> Ri64f64 { var v: T; var k: i64 = 0 }
struct <T> Ri64f64<*T> { var v: *T; var k: f64 = 0.0 }

struct <T> Rf32i32 { var v: T; var k: f32 = 0.0 }
struct <T> Rf32i32<*T> { var v: *T; var k: i32 = 0 }

struct <T> Rf32f16 { var v: T; var k: f32 = 0.0 }
struct <T> Rf32f16<*T> { var v: *T; var k: f16 = 0.0 }

fn main() -> i32 {
    var y: i32 = 3
    var a: i64 = 1
    var b: i32 = 1
    var c: u64 = 1
    var d: f64 = 1.5
    var e: f32 = 1.5
    var x0     = Ri64i32<*i32> { v: &y, k: a }
    var x1     = Ri32i8<*i32> { v: &y, k: b }
    var x2     = Ri32u64<*i32> { v: &y, k: b }
    var x3     = Ru64i64<*i32> { v: &y, k: c }
    var x4     = Ri32bool<*i32> { v: &y, k: b }
    var x5     = Rf64f32<*i32> { v: &y, k: d }
    var x6     = Ri32f32<*i32> { v: &y, k: b }
    var x7     = Ri64f64<*i32> { v: &y, k: a }
    var x8     = Rf32i32<*i32> { v: &y, k: e }
    var x9     = Rf32f16<*i32> { v: &y, k: e }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:40:{{[0-9]+}}: error [SC028E]: cannot convert 'i64' to 'i32'
// CHECK-NOT: error
// CHECK: k:41:{{[0-9]+}}: error [SC028E]: cannot convert 'i32' to 'i8'
// CHECK-NOT: error
// CHECK: k:42:{{[0-9]+}}: error [SC028E]: cannot convert 'i32' to 'u64'
// CHECK-NOT: error
// CHECK: k:43:{{[0-9]+}}: error [SC028E]: cannot convert 'u64' to 'i64'
// CHECK-NOT: error
// CHECK: k:44:{{[0-9]+}}: error [SC028E]: cannot convert 'i32' to 'bool'
// CHECK-NOT: error
// CHECK: k:45:{{[0-9]+}}: error [SC028E]: cannot convert 'f64' to 'f32'
// CHECK-NOT: error
// CHECK: k:46:{{[0-9]+}}: error [SC028E]: cannot convert 'i32' to 'f32'
// CHECK-NOT: error
// CHECK: k:47:{{[0-9]+}}: error [SC028E]: cannot convert 'i64' to 'f64'
// CHECK-NOT: error
// CHECK: k:48:{{[0-9]+}}: error [SC028E]: cannot convert 'f32' to 'i32'
// CHECK-NOT: error
// CHECK: k:49:{{[0-9]+}}: error [SC028E]: cannot convert 'f32' to 'f16'
// CHECK-NOT: error
