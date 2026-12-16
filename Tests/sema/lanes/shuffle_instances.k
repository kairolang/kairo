// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A generic value parameter as a shuffle index is checked at each
// instance with its argument: in range, else the out-of-range error at the use
// that makes the instance; an argument computed by an `eval fn` is the not-constant error.

eval fn nine() -> i32 {
    var m: i32? = 9  return m ?? 0 // a nullable: the call stays a call
}

fn <eval I: i32> pick(a: __builtin_f32x4) -> __builtin_f32x4 {
    return __builtin_simd_shuffle<__builtin_f32x4>(a, a, [I, I + 1, 0, 7])
}

fn main() -> i32 {
    var a: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var ok = pick<6>(a)
    var b = pick<9>(a)
    var c = pick<-1>(a)
    var d = pick<nine()>(a)
    return 0
}

// --- lit wiring ---
// CHECK: shuffle_instances.k:18:13: error [SC429E]: shuffle index 9 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: shuffle_instances.k:12:59: note [I900N]: in the instance made here, 'I' is 9
// CHECK: shuffle_instances.k:19:13: error [SC429E]: shuffle index -1 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: shuffle_instances.k:12:59: note [I900N]: in the instance made here, 'I' is -1
// CHECK: shuffle_instances.k:20:13: error [SC430E]: a shuffle index is an integer constant the compiler computes itself; this one calls an 'eval fn'
// CHECK: shuffle_instances.k:12:59: note [I900N]: in the instance made here, 'I' is computed by an 'eval fn'
