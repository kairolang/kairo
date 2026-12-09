// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=BASE --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu haswell 2>&1 || true; } | %FileCheck %s --check-prefix=AVX2 --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=KERN
//
// A type that holds a lane vector by value at any depth is level-dependent:
// a record field after a narrower one, a tuple element, a generic
// record's `T?` or `[T; 2]` field read through the instance, an ADT
// payload, a base class. Every held lane counts, so a record with a 256-
// and a 512-bit field needs both widths' features. Behind a pointer
// nothing is held.


struct Two {
    var a: __builtin_f32x4
    var b: __builtin_f32x8
}

struct <T> Box {
    var v: T?
}

struct <T> Arr {
    var v: [T; 2]
}

struct <T> Ptr {
    var p: *T
}

enum E {
    A { v: __builtin_f32x8 },
    B,
}

class Base {
    var w: __builtin_f32x8
}

class Derived derives Base {
    var n: i32
}

struct Mixed {
    var a: __builtin_f32x8
    var b: __builtin_f32x16
}

// BASE: level_held.k:[[@LINE+4]]:16: error [SC001E]: 'pub_two' is visible outside this file and takes 'Two' by value, which needs 'avx' at this file's CPU level
// BASE-NEXT: level_held.k:[[@LINE+3]]:16: note [I900N]: 'Two' holds '__builtin_f32x8' by value
// BASE-NEXT: level_held.k:[[@LINE+2]]:16: note [I900N]: mark it 'inline' or 'priv', or pass a pointer
// KERN: level_held.k:[[@LINE+1]]:16: error [SC001E]: a lane vector cannot be passed by value when the target has no vector registers enabled ('--kernel-mode')
pub fn pub_two(t: Two) { }

// BASE: level_held.k:[[@LINE+2]]:16: error [SC001E]: 'pub_tup' is visible outside this file and takes '(__builtin_f32x8, i32)' by value, which needs 'avx'
// BASE-NEXT: note [I900N]: '(__builtin_f32x8, i32)' holds '__builtin_f32x8' by value
pub fn pub_tup(t: (__builtin_f32x8, i32)) { }

// BASE: level_held.k:[[@LINE+2]]:16: error [SC001E]: 'pub_box' is visible outside this file and takes 'Box<__builtin_f32x8>' by value, which needs 'avx'
// BASE-NEXT: note [I900N]: 'Box<__builtin_f32x8>' holds '__builtin_f32x8' by value
pub fn pub_box(b: Box<__builtin_f32x8>) { }

// BASE: level_held.k:[[@LINE+1]]:16: error [SC001E]: 'pub_arr' is visible outside this file and takes 'Arr<__builtin_f64x4>' by value, which needs 'avx'
pub fn pub_arr(b: Arr<__builtin_f64x4>) { }

// BASE: level_held.k:[[@LINE+1]]:15: error [SC001E]: 'pub_en' is visible outside this file and takes 'E' by value, which needs 'avx'
pub fn pub_en(e: E) { }

// BASE: level_held.k:[[@LINE+1]]:16: error [SC001E]: 'pub_der' is visible outside this file and takes 'Derived' by value, which needs 'avx'
pub fn pub_der(d: Derived) { }

// BASE: level_held.k:[[@LINE+4]]:16: error [SC001E]: 'pub_mix' is visible outside this file and takes 'Mixed' by value, which needs 'avx' and 'avx512f' at this file's CPU level
// BASE-NEXT: note [I900N]: 'Mixed' holds '__builtin_f32x16' by value
// AVX2: level_held.k:[[@LINE+2]]:16: error [SC001E]: 'pub_mix' is visible outside this file and takes 'Mixed' by value, which needs 'avx512f' at this file's CPU level
// KERN: level_held.k:[[@LINE+1]]:16: error [SC001E]: a lane vector cannot be passed
pub fn pub_mix(m: Mixed) { }

// BASE: level_held.k:[[@LINE+1]]:21: error [SC001E]: 'pub_ret' is visible outside this file and returns 'Two' by value, which needs 'avx'
pub fn pub_ret() -> Two { return Two{ a: __builtin_simd_splat<__builtin_f32x4>(0.0), b: __builtin_simd_splat<__builtin_f32x8>(0.0) } }

// BASE: level_held.k:[[@LINE+2]]:18: error [SC001E]: a function value of type 'fn (Mixed)' needs 'avx' and 'avx512f' at this file's CPU level
// AVX2: level_held.k:[[@LINE+1]]:18: error [SC001E]: a function value of type 'fn (Mixed)' needs 'avx512f' at this file's CPU level
pub fn pub_fp(f: fn(Mixed)) { }

pub fn pub_ptr(p: Ptr<__builtin_f32x16>, q: *Two) { }
