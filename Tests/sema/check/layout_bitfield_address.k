// A `@fieldwidth` field has no address: every `&` form, an `@inout`
// argument's marker and `offsetof` are refused. Reading, assigning and
// passing the value are not.

struct Bits {
    @fieldwidth(3) var a: u8
    @fieldwidth(4) var ok: u32
    var plain: u32
}

fn bump(@inout x: u32) { x += 1 }

fn take(x: u32) -> u32 { return x }

fn main() -> i32 {
    var b = Bits()
    var *p = &b.ok
    bump(&b.ok)
    var unsafe *q = unsafe &b.ok
    var o = offsetof Bits.ok
    var c = const &b.ok
    var *fine = &b.plain
    b.ok += take(b.ok)
    bump(&b.plain)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_address.k:17:14: error [SC475E]: 'ok' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_address.k:18:10: error [SC475E]: 'ok' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_address.k:19:28: error [SC475E]: 'ok' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_address.k:20:13: error [SC475E]: 'ok' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_address.k:21:13: error [SC475E]: 'ok' is a '@fieldwidth' field and has no address
