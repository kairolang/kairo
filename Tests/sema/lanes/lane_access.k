// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Lane access on all 42 types: a constant index 0 and N-1 is a
// lane, N is SC291E, and -1 is SC075E as for an array index. A write needs a mutable place: a const
// vector is SC071E, and so is a lane of a temporary. A lane is no object,
// so it cannot bind to an `@inout` parameter. A list literal
// has exactly N elements, each typed against the lane type.

fn idx_i8x16(v_i8x16: __builtin_i8x16) {
    var a = v_i8x16[0]
    var b = v_i8x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 16 is out of range for '__builtin_i8x16', which has 16 lanes
    var c = v_i8x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i8x16[-1]
}

fn idx_i8x32(v_i8x32: __builtin_i8x32) {
    var a = v_i8x32[0]
    var b = v_i8x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 32 is out of range for '__builtin_i8x32', which has 32 lanes
    var c = v_i8x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i8x32[-1]
}

fn idx_i8x64(v_i8x64: __builtin_i8x64) {
    var a = v_i8x64[0]
    var b = v_i8x64[63]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 64 is out of range for '__builtin_i8x64', which has 64 lanes
    var c = v_i8x64[64]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i8x64[-1]
}

fn idx_u8x16(v_u8x16: __builtin_u8x16) {
    var a = v_u8x16[0]
    var b = v_u8x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 16 is out of range for '__builtin_u8x16', which has 16 lanes
    var c = v_u8x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u8x16[-1]
}

fn idx_u8x32(v_u8x32: __builtin_u8x32) {
    var a = v_u8x32[0]
    var b = v_u8x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 32 is out of range for '__builtin_u8x32', which has 32 lanes
    var c = v_u8x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u8x32[-1]
}

fn idx_u8x64(v_u8x64: __builtin_u8x64) {
    var a = v_u8x64[0]
    var b = v_u8x64[63]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 64 is out of range for '__builtin_u8x64', which has 64 lanes
    var c = v_u8x64[64]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u8x64[-1]
}

fn idx_i16x8(v_i16x8: __builtin_i16x8) {
    var a = v_i16x8[0]
    var b = v_i16x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_i16x8', which has 8 lanes
    var c = v_i16x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i16x8[-1]
}

fn idx_i16x16(v_i16x16: __builtin_i16x16) {
    var a = v_i16x16[0]
    var b = v_i16x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_i16x16', which has 16 lanes
    var c = v_i16x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i16x16[-1]
}

fn idx_i16x32(v_i16x32: __builtin_i16x32) {
    var a = v_i16x32[0]
    var b = v_i16x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 32 is out of range for '__builtin_i16x32', which has 32 lanes
    var c = v_i16x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i16x32[-1]
}

fn idx_u16x8(v_u16x8: __builtin_u16x8) {
    var a = v_u16x8[0]
    var b = v_u16x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_u16x8', which has 8 lanes
    var c = v_u16x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u16x8[-1]
}

fn idx_u16x16(v_u16x16: __builtin_u16x16) {
    var a = v_u16x16[0]
    var b = v_u16x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_u16x16', which has 16 lanes
    var c = v_u16x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u16x16[-1]
}

fn idx_u16x32(v_u16x32: __builtin_u16x32) {
    var a = v_u16x32[0]
    var b = v_u16x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 32 is out of range for '__builtin_u16x32', which has 32 lanes
    var c = v_u16x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u16x32[-1]
}

fn idx_i32x4(v_i32x4: __builtin_i32x4) {
    var a = v_i32x4[0]
    var b = v_i32x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_i32x4', which has 4 lanes
    var c = v_i32x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i32x4[-1]
}

fn idx_i32x8(v_i32x8: __builtin_i32x8) {
    var a = v_i32x8[0]
    var b = v_i32x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_i32x8', which has 8 lanes
    var c = v_i32x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i32x8[-1]
}

fn idx_i32x16(v_i32x16: __builtin_i32x16) {
    var a = v_i32x16[0]
    var b = v_i32x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_i32x16', which has 16 lanes
    var c = v_i32x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i32x16[-1]
}

fn idx_u32x4(v_u32x4: __builtin_u32x4) {
    var a = v_u32x4[0]
    var b = v_u32x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_u32x4', which has 4 lanes
    var c = v_u32x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u32x4[-1]
}

fn idx_u32x8(v_u32x8: __builtin_u32x8) {
    var a = v_u32x8[0]
    var b = v_u32x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_u32x8', which has 8 lanes
    var c = v_u32x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u32x8[-1]
}

fn idx_u32x16(v_u32x16: __builtin_u32x16) {
    var a = v_u32x16[0]
    var b = v_u32x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_u32x16', which has 16 lanes
    var c = v_u32x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u32x16[-1]
}

fn idx_i64x2(v_i64x2: __builtin_i64x2) {
    var a = v_i64x2[0]
    var b = v_i64x2[1]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 2 is out of range for '__builtin_i64x2', which has 2 lanes
    var c = v_i64x2[2]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i64x2[-1]
}

fn idx_i64x4(v_i64x4: __builtin_i64x4) {
    var a = v_i64x4[0]
    var b = v_i64x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_i64x4', which has 4 lanes
    var c = v_i64x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i64x4[-1]
}

fn idx_i64x8(v_i64x8: __builtin_i64x8) {
    var a = v_i64x8[0]
    var b = v_i64x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_i64x8', which has 8 lanes
    var c = v_i64x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_i64x8[-1]
}

fn idx_u64x2(v_u64x2: __builtin_u64x2) {
    var a = v_u64x2[0]
    var b = v_u64x2[1]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 2 is out of range for '__builtin_u64x2', which has 2 lanes
    var c = v_u64x2[2]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u64x2[-1]
}

fn idx_u64x4(v_u64x4: __builtin_u64x4) {
    var a = v_u64x4[0]
    var b = v_u64x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_u64x4', which has 4 lanes
    var c = v_u64x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u64x4[-1]
}

fn idx_u64x8(v_u64x8: __builtin_u64x8) {
    var a = v_u64x8[0]
    var b = v_u64x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_u64x8', which has 8 lanes
    var c = v_u64x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_u64x8[-1]
}

fn idx_f32x4(v_f32x4: __builtin_f32x4) {
    var a = v_f32x4[0]
    var b = v_f32x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_f32x4', which has 4 lanes
    var c = v_f32x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f32x4[-1]
}

fn idx_f32x8(v_f32x8: __builtin_f32x8) {
    var a = v_f32x8[0]
    var b = v_f32x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_f32x8', which has 8 lanes
    var c = v_f32x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f32x8[-1]
}

fn idx_f32x16(v_f32x16: __builtin_f32x16) {
    var a = v_f32x16[0]
    var b = v_f32x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_f32x16', which has 16 lanes
    var c = v_f32x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f32x16[-1]
}

fn idx_f64x2(v_f64x2: __builtin_f64x2) {
    var a = v_f64x2[0]
    var b = v_f64x2[1]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 2 is out of range for '__builtin_f64x2', which has 2 lanes
    var c = v_f64x2[2]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f64x2[-1]
}

fn idx_f64x4(v_f64x4: __builtin_f64x4) {
    var a = v_f64x4[0]
    var b = v_f64x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_f64x4', which has 4 lanes
    var c = v_f64x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f64x4[-1]
}

fn idx_f64x8(v_f64x8: __builtin_f64x8) {
    var a = v_f64x8[0]
    var b = v_f64x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_f64x8', which has 8 lanes
    var c = v_f64x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_f64x8[-1]
}

fn idx_m8x16(v_m8x16: __builtin_m8x16) {
    var a = v_m8x16[0]
    var b = v_m8x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 16 is out of range for '__builtin_m8x16', which has 16 lanes
    var c = v_m8x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m8x16[-1]
}

fn idx_m8x32(v_m8x32: __builtin_m8x32) {
    var a = v_m8x32[0]
    var b = v_m8x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 32 is out of range for '__builtin_m8x32', which has 32 lanes
    var c = v_m8x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m8x32[-1]
}

fn idx_m8x64(v_m8x64: __builtin_m8x64) {
    var a = v_m8x64[0]
    var b = v_m8x64[63]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 64 is out of range for '__builtin_m8x64', which has 64 lanes
    var c = v_m8x64[64]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m8x64[-1]
}

fn idx_m16x8(v_m16x8: __builtin_m16x8) {
    var a = v_m16x8[0]
    var b = v_m16x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_m16x8', which has 8 lanes
    var c = v_m16x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m16x8[-1]
}

fn idx_m16x16(v_m16x16: __builtin_m16x16) {
    var a = v_m16x16[0]
    var b = v_m16x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_m16x16', which has 16 lanes
    var c = v_m16x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m16x16[-1]
}

fn idx_m16x32(v_m16x32: __builtin_m16x32) {
    var a = v_m16x32[0]
    var b = v_m16x32[31]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 32 is out of range for '__builtin_m16x32', which has 32 lanes
    var c = v_m16x32[32]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m16x32[-1]
}

fn idx_m32x4(v_m32x4: __builtin_m32x4) {
    var a = v_m32x4[0]
    var b = v_m32x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_m32x4', which has 4 lanes
    var c = v_m32x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m32x4[-1]
}

fn idx_m32x8(v_m32x8: __builtin_m32x8) {
    var a = v_m32x8[0]
    var b = v_m32x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_m32x8', which has 8 lanes
    var c = v_m32x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m32x8[-1]
}

fn idx_m32x16(v_m32x16: __builtin_m32x16) {
    var a = v_m32x16[0]
    var b = v_m32x16[15]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC291E]: index 16 is out of range for '__builtin_m32x16', which has 16 lanes
    var c = v_m32x16[16]
    // CHECK: lane_access.k:[[@LINE+1]]:23: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m32x16[-1]
}

fn idx_m64x2(v_m64x2: __builtin_m64x2) {
    var a = v_m64x2[0]
    var b = v_m64x2[1]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 2 is out of range for '__builtin_m64x2', which has 2 lanes
    var c = v_m64x2[2]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m64x2[-1]
}

fn idx_m64x4(v_m64x4: __builtin_m64x4) {
    var a = v_m64x4[0]
    var b = v_m64x4[3]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 4 is out of range for '__builtin_m64x4', which has 4 lanes
    var c = v_m64x4[4]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m64x4[-1]
}

fn idx_m64x8(v_m64x8: __builtin_m64x8) {
    var a = v_m64x8[0]
    var b = v_m64x8[7]
    // CHECK: lane_access.k:[[@LINE+1]]:21: error [SC291E]: index 8 is out of range for '__builtin_m64x8', which has 8 lanes
    var c = v_m64x8[8]
    // CHECK: lane_access.k:[[@LINE+1]]:22: error [SC075E]: literal '-1' does not fit in 'usize'
    var d = v_m64x8[-1]
}

fn bump(@inout x: f32) {
    x += 1.0
}

fn mk() -> __builtin_f32x4 {
    var z: __builtin_f32x4
    return z
}

fn writes(const c: __builtin_f32x4, m: __builtin_m32x4) {
    var a: __builtin_f32x4
    // CHECK: lane_access.k:[[@LINE+1]]:5: error [SC071E]: cannot assign to an element of 'c': 'c' is const
    c[0] = 1.0
    // CHECK: lane_access.k:[[@LINE+1]]:5: error [SC071E]: cannot assign to a lane of a temporary '__builtin_f32x4'
    mk()[0] = 2.0
    // CHECK: lane_access.k:[[@LINE+2]]:10: error [SC420E]: a lane of '__builtin_f32x4' has no address
    // CHECK: note [I900N]: take '&v', or copy the lane into a variable
    bump(&a[0])
    var mm = m
    mm[1] = true
    mm[2] &= false
}

fn literals(x: f32, i: i32) {
    var ok1: __builtin_f32x4 = [x, x + 1.0, 2.0, 3]
    var ok2: __builtin_m32x4 = [true, false, x > 0.0, true]
    var ok3: __builtin_i64x2 = [i, 7]
    // CHECK: lane_access.k:[[@LINE+1]]:31: error [SC421E]: '__builtin_f32x4' has 4 lanes; the literal has 5 elements
    var e1: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0, 5.0]
    // CHECK: lane_access.k:[[@LINE+1]]:31: error [SC421E]: '__builtin_f32x4' has 4 lanes; the literal has 0 elements
    var e2: __builtin_f32x4 = []
    // CHECK: lane_access.k:[[@LINE+1]]:32: error [SC028E]: cannot convert 'f64' to 'i32'
    var e3: __builtin_i32x4 = [1.5, 2, 3, 4]
    // CHECK: lane_access.k:[[@LINE+4]]:32: error [SC028E]: cannot convert 'i32' to 'bool'
    // CHECK: lane_access.k:[[@LINE+3]]:35: error [SC028E]: cannot convert 'i32' to 'bool'
    // CHECK: lane_access.k:[[@LINE+2]]:38: error [SC028E]: cannot convert 'i32' to 'bool'
    // CHECK: lane_access.k:[[@LINE+1]]:41: error [SC028E]: cannot convert 'i32' to 'bool'
    var e4: __builtin_m32x4 = [1, 0, 1, 0]
}
