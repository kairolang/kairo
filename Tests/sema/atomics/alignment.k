// An atomic is aligned to its size. A record that packs its fields tighter is an
// error where one of them is an atomic, or is of a type that holds one at any
// depth; '@align' on the field keeps it in place.

class Stats { pub var hits: atomic i64 = 0 }

struct Deep { var all: [Stats; 2] }

@packed struct Tight { var a: u8; var n: atomic i64 }

@pack(4) struct First { var n: atomic i64 }

@pack(2) struct Row { var a: u8; var n: [atomic i32; 2] }

@packed struct Held { var a: u8; var s: Stats }

@packed struct Deeper { var a: u8; var d: Deep }

@pack(2) struct <T> Box { var a: u8; var t: T }

fn instance(p: *Box<Stats>) { }

@packed struct Half { var a: u8; @align(4) var n: atomic i64 }

struct Bits { @fieldwidth(3) var n: atomic u32; @fieldwidth(5) var m: u32 }

@pack(8) struct Wide { var a: u8; var n: atomic i64 }

@pack(2) struct Raised { var a: u8; @align(8) var n: atomic i64 }

@packed struct Lifted { var a: u8; @align(8) var s: Stats }

@packed struct Byte { var a: u8; var n: atomic u8 }

@packed struct Pointers { var a: u8; var p: *Stats; var all: [Stats] }

@pack(2) struct <T> Safe { @align(8) var n: atomic i64; var t: T }

struct Least { var a: u8; @align(2) var n: atomic i64 }

fn accepted(a: *Box<i64>, b: *Safe<i64>) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: alignment.k:9:{{[0-9]+}}: error [SC510E]: field 'n' holds an atomic of 8 bytes, and '@packed' aligns the field to 1: an atomic is aligned to its size
// CHECK: '@align(8)' on the field keeps it aligned
// CHECK: alignment.k:11:{{[0-9]+}}: error [SC510E]: field 'n' holds an atomic of 8 bytes, and '@pack(4)' aligns the field to 4
// CHECK: alignment.k:13:{{[0-9]+}}: error [SC510E]: field 'n' holds an atomic of 4 bytes, and '@pack(2)' aligns the field to 2
// CHECK: alignment.k:15:{{[0-9]+}}: error [SC510E]: field 's' holds an atomic of 8 bytes
// CHECK: alignment.k:17:{{[0-9]+}}: error [SC510E]: field 'd' holds an atomic of 8 bytes
// CHECK: alignment.k:21:{{[0-9]+}}: error [SC510E]: field 't' holds an atomic of 8 bytes
// CHECK: alignment.k:23:{{[0-9]+}}: error [SC510E]: field 'n' holds an atomic of 8 bytes, and '@packed' aligns the field to 4
// CHECK: alignment.k:25:{{[0-9]+}}: error [SC510E]
// CHECK: a '@fieldwidth' field shares its bytes with the fields beside it
