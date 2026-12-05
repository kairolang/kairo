import self::lib::blk
fn main() -> i32 {
    var a = blk::Wrap::helper()
    var t: blk::Wrap::T = blk::mk()
    return a + t.x + blk::Wrap::Inner::helper()
}

// --- lit wiring -----------------------------------------------------------
// A pub import written in Wrap answers for Wrap, a value and a type; the
// named block nested in it is a scope of its own and does not.
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: block_import.k:5:40: error [R025E]: no member named 'helper' in module 'Inner'
