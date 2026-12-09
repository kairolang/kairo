// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not=SC388W
//
// The lane vector and mask spellings: all 42
// resolve with no import; a reserved shape outside the tables is R021E with
// the counts its lane comes in; every reserved spelling is refused as a
// declared name; a short name stays free, and the alias that names a lane
// type by its own short name is not a naming-style miss.

type f32x4 = __builtin_f32x4
type m32x4 = __builtin_m32x4
// CHECK: names.k:[[@LINE+1]]:6: warning [SC388W]: type alias 'Lane_vec' is not PascalCase
type Lane_vec = __builtin_f32x4

fn all42(
    a0: __builtin_i8x16, a1: __builtin_i8x32, a2: __builtin_i8x64,
    a3: __builtin_u8x16, a4: __builtin_u8x32, a5: __builtin_u8x64,
    a6: __builtin_i16x8, a7: __builtin_i16x16, a8: __builtin_i16x32,
    a9: __builtin_u16x8, b0: __builtin_u16x16, b1: __builtin_u16x32,
    b2: __builtin_i32x4, b3: __builtin_i32x8, b4: __builtin_i32x16,
    b5: __builtin_u32x4, b6: __builtin_u32x8, b7: __builtin_u32x16,
    b8: __builtin_i64x2, b9: __builtin_i64x4, c0: __builtin_i64x8,
    c1: __builtin_u64x2, c2: __builtin_u64x4, c3: __builtin_u64x8,
    c4: __builtin_f32x4, c5: __builtin_f32x8, c6: __builtin_f32x16,
    c7: __builtin_f64x2, c8: __builtin_f64x4, c9: __builtin_f64x8,
    d0: __builtin_m8x16, d1: __builtin_m8x32, d2: __builtin_m8x64,
    d3: __builtin_m16x8, d4: __builtin_m16x16, d5: __builtin_m16x32,
    d6: __builtin_m32x4, d7: __builtin_m32x8, d8: __builtin_m32x16,
    d9: __builtin_m64x2, e0: __builtin_m64x4, e1: __builtin_m64x8,
) { }

// The alias and the builtin are one type.
fn same(a: f32x4) -> __builtin_f32x4 { return a }

// A short name is a free identifier.
fn shadow() -> i32 {
    var i32x4 = 3
    return i32x4
}

// CHECK: names.k:[[@LINE+3]]:11: error [R021E]: unknown type name '__builtin_f32x3'
// CHECK: names.k:[[@LINE+2]]:11: note [I900N]: 'f32' lanes come as x4, x8 and x16
// CHECK: names.k:[[@LINE+1]]:31: error [R021E]: unknown type name '__builtin_f16x8'
fn bad(x: __builtin_f32x3, y: __builtin_f16x8) { }
// CHECK: names.k:[[@LINE-1]]:31: note [I900N]: lane types are i8, u8, i16, u16, i32, u32, i64, u64, f32 and f64; masks are m8, m16, m32 and m64

// CHECK: names.k:[[@LINE+3]]:12: error [R021E]: unknown type name '__builtin_i128x2'
// CHECK: names.k:[[@LINE+2]]:12: note [I900N]: lane types are
// CHECK: names.k:[[@LINE+1]]:33: error [R021E]: unknown type name '__builtin_m32x3'
fn bad2(x: __builtin_i128x2, y: __builtin_m32x3, z: __builtin_u8x2) { }
// CHECK: names.k:[[@LINE-1]]:33: note [I900N]: 'm32' masks come as x4, x8 and x16
// CHECK: names.k:[[@LINE-2]]:53: error [R021E]: unknown type name '__builtin_u8x2'
// CHECK: names.k:[[@LINE-3]]:53: note [I900N]: 'u8' lanes come as x16, x32 and x64

// CHECK: names.k:[[@LINE+1]]:17: error [R024E]: '__builtin_f32x4' is a primitive type; it has no members and takes no generic arguments
fn qualified(x: __builtin_f32x4::Inner) { }
