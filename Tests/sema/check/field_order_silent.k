// No OPT003W where the declared order is already the smallest, where
// the padding only moves, where the compiler stores the fields in a
// better order itself, or where the layout is not the compiler's to
// judge: unions, @packed, generics, C++ types, FFI records. An @align
// record keeps its declared order and is reported when that order wastes
// padding.

ffi "c++" import "string"

// Already ordered by alignment.
struct Good { var b: u64; var a: u8; var c: u8 }

// Interior padding reordering only moves to the end: 16 bytes either way.
struct Moves { var a: u8; var b: u64 }

// Three fields, and still nothing to gain: 8 bytes in every order.
struct Tight { var a: u16; var b: u8; var c: u32 }

union U { var a: u8; var b: u64; var c: u8 }

@packed
struct Packed { var a: u8; var b: u64; var c: u8 }

@align(16)
struct Aligned { var a: u8; var b: u64; var c: u8 }

struct FieldAlign { var a: u8; @align(8) var b: u32; var c: u8 }

struct <T> Gen { var a: u8; var b: T; var c: u8 }

struct Cxx { var a: u8; var s: cxx::std::string; var c: u8 }

ffi "c" struct CLayout { var a: u8; var b: u64; var c: u8 }

enum <T> GenEnum {
    V { x: u8, y: T, z: u8 },
    W,
}

// Behind a tag in the common prefix, narrowest first is already the
// smallest: x and z fill the gap after the tag.
enum Even {
    P { x: u8, z: u8, y: u64 },
    Q,
}

// The definition's @packed holds through a forward declaration.
struct FwdPacked
@packed
struct FwdPacked { var a: u8; var b: u64; var c: u8 }

// Stored b, a, c by the compiler: silent.
struct Control { var a: u8; var b: u64; var c: u8 }

fn main() -> i32 {
    var g = Gen<u64> { a: 1, b: 2, c: 3 }
    return 0
}

// An enum is as large as its widest payload: Small would drop from 24 to
// 16 bytes, but Big keeps the enum at 32 either way.
enum Wide {
    Big { a: u64, b: u64, c: u64 },
    Small { x: u8, y: u64, z: u8 },
}

// Two payloads equally wide, and only one can shrink: the enum stays 24.
enum Tie {
    A { x: u8, y: u64, z: u8 },
    B { p: u64, q: u64 },
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK-NOT: OPT003
// CHECK: field_order_silent.k:22:8: warning [OPT003W]: 'Aligned' is 32 bytes; ordered by alignment it would be 16
// CHECK: field_order_silent.k:22:22: note [OPT003N]: order the fields b, a, c
// CHECK: field_order_silent.k:24:8: warning [OPT003W]: 'FieldAlign' is 16 bytes; ordered by alignment it would be 8
// CHECK: field_order_silent.k:24:25: note [OPT003N]: order the fields b, a, c
// CHECK-NOT: error
// CHECK-NOT: OPT003
