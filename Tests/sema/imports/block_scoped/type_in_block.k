// A type an import in a block brings is a type in that block only.

fn inside() -> i32 {
    import self::lib::math::Pair
    var p: Pair = Pair()
    return p.a + p.b
}

fn outside(p: Pair) -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: type_in_block.k:9:15: error [R021E]: unknown type name 'Pair'
