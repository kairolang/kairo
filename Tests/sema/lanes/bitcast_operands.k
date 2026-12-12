// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// `__builtin_bitcast` takes two trivially copyable types of one size. A pair
// that is not is an error from Sema at the call, in a run-time body and in an
// eval context alike; the backend never sees it.

struct Pair {
    var a: u32
    var b: u32
}

struct Holder {
    var s: string
}

eval GOOD: u32 = __builtin_bitcast<u32, f32>(1.0 as f32)

eval fn bits(x: f64) -> u64 {
    return __builtin_bitcast<u64, f64>(x)
}

fn accepted(x: u32, d: f64, v: __builtin_f32x4, p: Pair) {
    var a = __builtin_bitcast<f32, u32>(x)
    var b = __builtin_bitcast<u64, f64>(d)
    var c = __builtin_bitcast<__builtin_u32x4, __builtin_f32x4>(v)
    var e = __builtin_bitcast<__builtin_u64x2, __builtin_f32x4>(v)
    var f = __builtin_bitcast<u64, Pair>(p)
    var g = __builtin_bitcast<Pair, u64>(b)
    var h = __builtin_bitcast<__builtin_f32x4, __builtin_u64x2>(e)
}

fn <T> dependent(t: T) -> u64 {
    return __builtin_bitcast<u64, T>(t)
}

fn refused(x: u32, v: __builtin_f32x4, s: string, h: Holder, w: u64) {
    // CHECK: bitcast_operands.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_bitcast' needs two types of one size: 'u64' is 8 bytes, 'u32' is 4 bytes
    // CHECK: bitcast_operands.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: this value is 4 bytes
    var e1 = __builtin_bitcast<u64, u32>(x)
    // CHECK: bitcast_operands.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_bitcast' needs two types of one size: '__builtin_u64x4' is 32 bytes, '__builtin_f32x4' is 16 bytes
    // CHECK: bitcast_operands.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: this value is 16 bytes
    var e2 = __builtin_bitcast<__builtin_u64x4, __builtin_f32x4>(v)
    // CHECK: bitcast_operands.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_bitcast' needs trivially copyable types, and 'string' is not
    // CHECK: bitcast_operands.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: this is the value being reinterpreted
    var e3 = __builtin_bitcast<__builtin_u64x2, string>(s)
    // CHECK: bitcast_operands.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_bitcast' needs trivially copyable types, and 'Holder' is not
    var e4 = __builtin_bitcast<Holder, u64>(w)
    // CHECK: bitcast_operands.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_bitcast' needs trivially copyable types, and 'Holder' is not
    var e5 = __builtin_bitcast<u64, Holder>(h)
}

// CHECK: bitcast_operands.k:[[@LINE+1]]:17: error [SC001E]: '__builtin_bitcast' needs two types of one size: 'u64' is 8 bytes, 'u32' is 4 bytes
eval BAD: u64 = __builtin_bitcast<u64, u32>(1 as u32)
