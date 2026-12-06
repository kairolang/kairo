// `@packed` takes no arguments. Written with one it is SC144E and acts as
// if absent: the record keeps its natural layout. Written bare it packs.

@packed(x) struct P { var a: u8; var b: i64; var c: u8 }

@packed struct PB { var a: u8; var b: i64; var c: u8 }

// Each function exists only when its record has the size named: the
// rejected `@packed` leaves P stored as any record is (b, a, c: 16 bytes),
// the bare one packs PB to 10.
eval if sizeof P == 16 { fn p_natural() -> i32 { return 0 } }

eval if sizeof PB == 10 { fn pb_packed() -> i32 { return 0 } }

fn main() -> i32 { return p_natural() + pb_packed() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: rejected_packed_attr_no_effect.k:4:1: error [SC144E]: '@packed' takes no arguments
