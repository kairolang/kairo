// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=BASE --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu haswell 2>&1 || true; } | %FileCheck %s --check-prefix=AVX2 --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu skylake-avx512 2>&1 || true; } | %FileCheck %s --check-prefix=AVX512 --allow-empty --implicit-check-not=error
// RUN: %if sysroot-aarch64-linux-musl %{ { %kairo %s --type-check-only --target aarch64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=ARM --allow-empty --implicit-check-not=error %}
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=KERN
//
// A lane vector crosses a call by value only where both sides use one
// form. The x86-64 key features: none for 128 bits, `avx` for 256,
// `avx512f` and `avx` for 512. A function another file or C can call, not
// `inline` and not generic, needs them in the file's level;
// so does an `@export` one, whatever its visibility; a function value
// type needs them. Pointers and `@inout` are no by-value
// occurrence. AArch64 has no key feature. `--kernel-mode` turns the vector
// registers off: every by-value occurrence is refused.

// AVX512-NOT: error
// ARM-NOT: error

// BASE: level.k:[[@LINE+3]]:15: error [SC001E]: 'takes8' is visible outside this file and takes '__builtin_f32x8' by value, which needs 'avx' at this file's CPU level
// BASE: level.k:[[@LINE+2]]:15: note [I900N]: mark it 'inline' or 'priv', or pass a pointer
// KERN: level.k:[[@LINE+1]]:15: error [SC001E]: a lane vector cannot be passed by value when the target has no vector registers enabled ('--kernel-mode')
pub fn takes8(v: __builtin_f32x8) -> f32 { return v[0] }

// BASE: level.k:[[@LINE+3]]:19: error [SC001E]: 'ret16' is visible outside this file and returns '__builtin_f32x16' by value, which needs 'avx512f' and 'avx' at this file's CPU level
// AVX2: level.k:[[@LINE+2]]:19: error [SC001E]: 'ret16' is visible outside this file and returns '__builtin_f32x16' by value, which needs 'avx512f' at this file's CPU level
// KERN: level.k:[[@LINE+1]]:19: error [SC001E]: a lane vector cannot be passed
pub fn ret16() -> __builtin_f32x16 { return __builtin_simd_splat<__builtin_f32x16>(1.0) }

// 128 bits has one form at every x86-64 level.
// KERN: level.k:[[@LINE+1]]:15: error [SC001E]: a lane vector cannot be passed
pub fn takes4(v: __builtin_f32x4) -> f32 { return v[0] }

// KERN: level.k:[[@LINE+1]]:19: error [SC001E]: a lane vector cannot be passed
pub inline fn inl(v: __builtin_f32x8) -> f32 { return v[0] }
// KERN: level.k:[[@LINE+1]]:16: error [SC001E]: a lane vector cannot be passed
priv fn hidden(v: __builtin_f32x8) -> f32 { return v[0] }
pub fn byptr(v: *__builtin_f32x8) -> f32 { return (*v)[0] }
pub fn inout(@inout v: __builtin_f32x8) { v[0] = 1.0 }
pub fn <T> gen(v: T) -> T { return v }

// BASE: level.k:[[@LINE+3]]:28: error [SC001E]: 'exp' is visible outside this file and takes '__builtin_m32x8' by value, which needs 'avx' at this file's CPU level
// BASE: level.k:[[@LINE+2]]:28: note [I900N]: pass a pointer, or build this file at a level with 'avx'
// KERN: level.k:[[@LINE+1]]:28: error [SC001E]: a lane vector cannot be passed
@export("exp") priv fn exp(v: __builtin_m32x8) -> i32 { return 0 }

// BASE: level.k:[[@LINE+3]]:14: error [SC001E]: a function value of type 'fn (__builtin_f32x8) -> f32' needs 'avx' at this file's CPU level
// BASE: level.k:[[@LINE+2]]:14: note [I900N]: take the vector by pointer
// KERN: level.k:[[@LINE+1]]:14: error [SC001E]: a lane vector cannot be passed
pub fn fp(f: fn(__builtin_f32x8) -> f32) { }

// A record or a nullable holding one is level-dependent too.
// BASE: level.k:[[@LINE+3]]:12: error [SC001E]: 'opt' is visible outside this file and takes '__builtin_f64x4?' by value, which needs 'avx' at this file's CPU level
// BASE: level.k:[[@LINE+2]]:12: note [I900N]: '__builtin_f64x4?' holds '__builtin_f64x4' by value
// KERN: level.k:[[@LINE+1]]:12: error [SC001E]: a lane vector cannot be passed
pub fn opt(v: __builtin_f64x4?) { }

struct Wide {
    var a: __builtin_i64x4
}

// BASE: level.k:[[@LINE+3]]:12: error [SC001E]: 'rec' is visible outside this file and takes 'Wide' by value, which needs 'avx' at this file's CPU level
// BASE: level.k:[[@LINE+2]]:12: note [I900N]: 'Wide' holds '__builtin_i64x4' by value
// KERN: level.k:[[@LINE+1]]:12: error [SC001E]: a lane vector cannot be passed
pub fn rec(w: Wide) { }
