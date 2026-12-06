// -Wfield-order reports every record whose declared field order wastes
// padding. One the compiler stores in a better order says the size as
// declared and the size as stored, and its note the stored order; one that
// keeps its declared order is reported as it is without the flag. A record
// no order makes smaller stays silent.

fn tick() -> u64 { return 1 }

struct S { var a: u8; var b: u64; var c: u8 }

class Node {
    var tag:  u8
    var id:   u64
    var flag: bool = false
    var hash: u32
}

// p and q tie on alignment and keep their declared order, as a and b do.
struct Ties { var a: u8; var p: u32; var b: u8; var q: u32 }

enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

// Kept as declared: no field crosses a default that runs code.
struct Lim {
    var a: u8  = 1
    var x: u64 = tick()
    var b: u8  = 2
    var y: u64 = tick()
    var c: u8  = 3
}

// Reordered between the defaults that run code, and still larger than the
// same fields with nothing in their way: stored big, n, m, tail.
struct Part {
    var n:    u8  = 1
    var big:  u64 = 7
    var m:    u8  = n + 1
    var tail: u64 = 9
    var o:    u8  = n + 2
}

struct Tight { var a: u64; var b: u32; var c: u8; var d: u8 }
struct Pair { var a: u8; var b: u64 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -Wfield-order 2>&1 || true; } | %FileCheck %s
// CHECK: field_order_all_flag.k:9:8: warning [OPT003W]: 'S' is 24 bytes in declaration order; its fields are stored reordered, in 16
// CHECK: field_order_all_flag.k:9:16: note [OPT003N]: stored in the order b, a, c
// CHECK: field_order_all_flag.k:11:7: warning [OPT003W]: 'Node' is 24 bytes in declaration order; its fields are stored reordered, in 16
// CHECK: field_order_all_flag.k:12:9: note [OPT003N]: stored in the order id, hash, tag, flag
// CHECK: field_order_all_flag.k:19:8: warning [OPT003W]: 'Ties' is 16 bytes in declaration order; its fields are stored reordered, in 12
// CHECK: field_order_all_flag.k:19:19: note [OPT003N]: stored in the order p, q, a, b
// CHECK: field_order_all_flag.k:22:5: warning [OPT003W]: the payload of 'Shape::Tri' is 24 bytes in declaration order; its fields are stored reordered, in 16
// CHECK: field_order_all_flag.k:22:11: note [OPT003N]: stored in the order x, z, y
// CHECK: field_order_all_flag.k:28:8: warning [OPT003W]: 'Lim' is 40 bytes; ordered by alignment it would be 24
// CHECK: field_order_all_flag.k:29:9: note [OPT003N]: order the fields x, y, a, b, c
// CHECK: field_order_all_flag.k:38:8: warning [OPT003W]: 'Part' is 32 bytes; ordered by alignment it would be 24
// CHECK: field_order_all_flag.k:39:9: note [OPT003N]: order the fields big, tail, n, m, o
// CHECK-NOT: OPT003

// Without the flag only the records that keep a wasteful order are named.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET
// QUIET-NOT: stored reordered
// QUIET: field_order_all_flag.k:28:8: warning [OPT003W]: 'Lim' is 40 bytes; ordered by alignment it would be 24
// QUIET: field_order_all_flag.k:38:8: warning [OPT003W]: 'Part' is 32 bytes; ordered by alignment it would be 24
// QUIET-NOT: OPT003W

// The flag is listed, and the code explains the rule.
// RUN: %kairo --help | %FileCheck %s --check-prefix=HELP
// HELP: -Wfield-order
// RUN: %kairo --explain OPT003W | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: field order wastes padding
// EXPLAIN: -Wfield-order
