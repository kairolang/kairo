// A record whose declared field order leaves padding that ordering the
// fields by alignment removes is warned (OPT003W), with the sizes as
// written and as reordered, and a note that lists the order.

struct S { var a: u8; var b: u64; var c: u8 }

class Node {
    var tag:  u8
    var id:   u64
    var flag: bool = false
    var hash: u32
}

struct Inner { var x: u64; var y: u8 }

// Inner is 16 bytes at alignment 8: a struct field sized like any other.
struct Outer { var a: u8; var i: Inner; var b: u8 }

// Equal alignments keep their declared order: p before q.
struct Ties { var a: u8; var p: u32; var b: u8; var q: u32 }

// Primitive payloads hold the tag in their common prefix: x after the
// tag at 1, y at 8, z at 16 is 24 bytes; narrowest first is 16.
enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

// The widest-first order is the better one even behind a tag.
enum Msg {
    Big { a: u16, b: u64, c: u16, d: u64, e: u32 },
    None,
}

// Two fields behind a u8 tag: y at 8, x at 16 is 24 bytes; x first, 16.
enum Two {
    A { y: u64, x: u8 },
    B,
}

// Reported once, at the definition.
struct Fwd
struct Fwd { var a: u8; var b: u64; var c: u8 }

// Two payloads equally wide: the enum shrinks only with both reordered,
// so both are reported.
enum Both {
    A { x: u8, y: u64, z: u8 },
    B { p: u8, q: u64, r: u8 },
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: field_order_fires.k:5:8: warning [OPT003W]: 'S' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:5:16: note [OPT003N]: order the fields b, a, c
// CHECK: field_order_fires.k:7:7: warning [OPT003W]: 'Node' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:8:9: note [OPT003N]: order the fields id, hash, tag, flag
// CHECK: field_order_fires.k:17:8: warning [OPT003W]: 'Outer' is 32 bytes; ordered by alignment it would be 24
// CHECK: field_order_fires.k:17:20: note [OPT003N]: order the fields i, a, b
// CHECK: field_order_fires.k:20:8: warning [OPT003W]: 'Ties' is 16 bytes; ordered by alignment it would be 12
// CHECK: field_order_fires.k:20:19: note [OPT003N]: order the fields p, q, a, b
// CHECK: field_order_fires.k:25:5: warning [OPT003W]: the payload of 'Shape::Tri' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:25:11: note [OPT003N]: order the fields x, z, y
// CHECK: field_order_fires.k:32:5: warning [OPT003W]: the payload of 'Msg::Big' is 40 bytes; ordered by alignment it would be 32
// CHECK: field_order_fires.k:32:11: note [OPT003N]: order the fields b, d, e, a, c
// CHECK: field_order_fires.k:38:5: warning [OPT003W]: the payload of 'Two::A' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:38:9: note [OPT003N]: order the fields x, y
// CHECK: field_order_fires.k:44:8: warning [OPT003W]: 'Fwd' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:44:18: note [OPT003N]: order the fields b, a, c
// CHECK: field_order_fires.k:49:5: warning [OPT003W]: the payload of 'Both::A' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:49:9: note [OPT003N]: order the fields x, z, y
// CHECK: field_order_fires.k:50:5: warning [OPT003W]: the payload of 'Both::B' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_fires.k:50:9: note [OPT003N]: order the fields p, r, q
// CHECK-NOT: OPT003

// The code explains itself.
// RUN: %kairo --explain OPT003W | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: field order wastes padding
// RUN: %kairo --explain OPT003N | %FileCheck %s --check-prefix=NOTE
// NOTE: suggested field order
