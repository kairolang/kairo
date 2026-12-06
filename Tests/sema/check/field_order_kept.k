// OPT003W is for a record whose stored order wastes padding the compiler
// may not remove itself. A record it stores in a better order than
// declared is silent; one that keeps its declared order and wastes
// padding in it is reported, with the order that would not.

fn tick() -> u64 { return 1 }

// Stored b, a, c by the compiler: nothing to say.
struct S { var a: u8; var b: u64; var c: u8 }

class Node {
    var tag:  u8
    var id:   u64
    var flag: bool = false
    var hash: u32
}

enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

// `@align` on the record or on a field: the layout asked for is kept.
@align(16) struct A16 { var a: u8; var b: u64; var c: u8 }
struct FA { var a: u8; @align(8) var b: u8; var c: u64; var d: u8 }

// A field of a type with a destructor: built and destroyed in order.
class Noisy {
    var id: i32 = 0
    fn Noisy(self) { }
    @move fn Noisy(self, other: Self) = default
    fn op finally(self) { }
}

struct Held {
    var a:      u8
    var b:      u64
    var first:  Noisy
    var c:      u8
    var d:      u64
    var second: Noisy
}

// A field whose size is not known where the order is decided.
enum Kind {
    Wide { v: u64 },
    Narrow { w: u32 },
    Empty,
}

struct WithAdt { var a: u8; var s: Kind = .Empty; var b: u64; var c: u8 }
struct WithOpt { var a: u8; var n: i32?; var b: u64; var c: u8 }

// No field crosses a default that runs code.
struct Lim {
    var a: u8  = 1
    var x: u64 = tick()
    var b: u8  = 2
    var y: u64 = tick()
    var c: u8  = 3
}

// A payload with a field that is not plain bytes keeps its order.
enum Frame {
    Mixed { x: u8, n: i32?, y: u64, z: u8 },
    Idle,
}

// `@layout(declared)` asks for the declared order, on a record and on an
// enum's payloads.
@layout(declared) struct Wire { var kind: u8; var len: u64; var crc: u8 }

@layout(declared)
enum Pinned {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

// Not measured at all.
union U { var a: u8; var b: u64 }
@packed struct P { var a: u8; var b: u64; var c: u8 }
struct <T> G { var a: u8; var b: T; var c: u8 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: 'S' is
// CHECK-NOT: 'Node' is
// CHECK-NOT: 'Shape::
// CHECK: field_order_kept.k:25:19: warning [OPT003W]: 'A16' is 32 bytes; ordered by alignment it would be 16
// CHECK: field_order_kept.k:25:29: note [OPT003N]: order the fields b, a, c
// CHECK: field_order_kept.k:26:8: warning [OPT003W]: 'FA' is 32 bytes; ordered by alignment it would be 16
// CHECK: field_order_kept.k:26:17: note [OPT003N]: order the fields c, b, a, d
// CHECK: field_order_kept.k:36:8: warning [OPT003W]: 'Held' is 40 bytes; ordered by alignment it would be 32
// CHECK: field_order_kept.k:37:9: note [OPT003N]: order the fields b, d, first, second, a, c
// CHECK: field_order_kept.k:52:8: warning [OPT003W]: 'WithAdt' is 40 bytes; ordered by alignment it would be 32
// CHECK: field_order_kept.k:52:22: note [OPT003N]: order the fields s, b, a, c
// CHECK: field_order_kept.k:53:8: warning [OPT003W]: 'WithOpt' is 32 bytes; ordered by alignment it would be 24
// CHECK: field_order_kept.k:53:22: note [OPT003N]: order the fields b, n, a, c
// CHECK: field_order_kept.k:56:8: warning [OPT003W]: 'Lim' is 40 bytes; ordered by alignment it would be 24
// CHECK: field_order_kept.k:57:9: note [OPT003N]: order the fields x, y, a, b, c
// CHECK: field_order_kept.k:66:5: warning [OPT003W]: the payload of 'Frame::Mixed' is 32 bytes; ordered by alignment it would be 24
// CHECK: field_order_kept.k:66:13: note [OPT003N]: order the fields y, n, x, z
// CHECK: field_order_kept.k:72:26: warning [OPT003W]: 'Wire' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_kept.k:72:37: note [OPT003N]: order the fields len, kind, crc
// CHECK: field_order_kept.k:76:5: warning [OPT003W]: the payload of 'Pinned::Tri' is 24 bytes; ordered by alignment it would be 16
// CHECK: field_order_kept.k:76:11: note [OPT003N]: order the fields x, z, y
// CHECK-NOT: OPT003
