// Lane vector, mask and lane query types in a serialized AST. The parsed
// tree spells each one as a name (`__builtin_f32x4`, `__builtin_m32x4`,
// `__builtin_simd_mask<V>`); Sema makes the canonical lane types from those
// names after the tree is read back, so the reloaded tree must type-check
// to the same verdict as the parsed one.

struct Pair {
    pub var a: __builtin_f32x4
    pub var m: __builtin_m32x4
    pub fn Pair(self, a: __builtin_f32x4) {
        self.a = a
        self.m = a == a
    }
}

fn <V> mask_of(v: V) -> __builtin_simd_mask<V> {
    var m: __builtin_simd_mask<V>
    return m
}

fn <V> lane_local(v: V) -> i32 {
    var x: __builtin_simd_lane<V>
    return 0
}

fn add(x: __builtin_f32x4, y: __builtin_f32x4) -> __builtin_f32x4 {
    return x + y
}

fn main() -> i32 {
    var f: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var i: __builtin_i32x4 = [1, 2, 3, 4]
    var p = Pair(add(f, f))
    var k = mask_of(i)
    var bad: __builtin_f32x4 = i
    return lane_local(i)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --verify-ast-roundtrip 2>&1 || true; } | %FileCheck %s --check-prefix=VERIFY --allow-empty
// VERIFY-NOT: I002F
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>/dev/null || true; } > %t.parsed
// RUN: { %kairo %s --syntax-only --print-ast=tree --ast-roundtrip 2>/dev/null || true; } > %t.reloaded
// RUN: diff %t.parsed %t.reloaded
// RUN: %FileCheck %s --check-prefix=TREE < %t.reloaded
// TREE: __builtin_m32x4
// TREE: __builtin_simd_mask
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.diag.parsed
// RUN: { %kairo %s --type-check-only --ast-roundtrip 2>&1 || true; } > %t.diag.reloaded
// RUN: diff %t.diag.parsed %t.diag.reloaded
// RUN: %FileCheck %s --check-prefix=DIAG < %t.diag.reloaded
// DIAG-NOT: error
// DIAG: lanes.k:35:32: error [SC028E]: cannot convert '__builtin_i32x4' to '__builtin_f32x4'
// DIAG-NOT: error
