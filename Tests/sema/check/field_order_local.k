// Records declared in a function body get the record checks of one at file
// scope: SC397E for a non-trivial field of an '@layout(c)' struct, SC481E for
// a non-trivial union field, SC369E for a zero-sized field of an 'ffi "c"'
// struct, OPT003W for wasted padding the compiler may not reorder, and SC442E
// for an instance of a local generic record whose zero-sized field moves the
// next one. The records beside each that must report are accepted.

class Keep {
    var v: u8 = 0
    fn Keep(self) { }
    @move fn Keep(self, other: Self) = default
    fn op finally(self) { }
}

struct Al0 { var z: [u64; 0] }

fn locals() -> i32 {
    // CHECK-DAG: field_order_local.k:[[@LINE+1]]:12: warning [OPT003W]: 'Wasteful' is 24 bytes; ordered by alignment it would be 16
    struct Wasteful { var a: Keep; var b: u64; var c: Keep }
    struct Packed { var a: u8; var b: u64; var c: u8 }

    // CHECK-DAG: field_order_local.k:[[@LINE+1]]:38: error [SC397E]: field 'a' of 'Plain' is not trivial
    @layout(c) struct Plain { var a: Keep }
    @layout(c) struct Bytes { var a: u8; var b: u64 }

    // CHECK-DAG: field_order_local.k:[[@LINE+1]]:27: error [SC481E]: field 'a' of union 'Either' has type 'Keep'
    union Either { var a: Keep; var b: u8 }
    union Words { var a: u32; var b: u8 }

    // CHECK-DAG: field_order_local.k:[[@LINE+1]]:32: error [SC369E]: field 'z' of 'ffi "c"' struct 'Cz' has type '[u64; 0]'
    ffi "c" struct Cz { var z: [u64; 0] }
    ffi "c" struct Cw { var z: u32 }

    // CHECK-DAG: field_order_local.k:[[@LINE+2]]:13: error [SC442E]: 'y' in 'Moved<Al0>' is at offset 8, but the backend stores it at offset 1
    struct <T> Moved { var x: u8; var m: T; var y: u8 }
    var a = Moved<Al0> { x: 1, y: 2 }
    var b = Moved<u64> { x: 1, y: 2 }
    return 0
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=OPT003W --implicit-check-not=SC397E --implicit-check-not=SC481E --implicit-check-not=SC369E --implicit-check-not=SC442E
