// `sizeof`, `alignof` and `offsetof` as eval constants for records mixing
// zero-sized and sized fields: a zero-sized field sits at the current
// offset rounded up to its alignment and advances nothing, so it may share
// its offset with the field after it or sit at the record's size. An
// over-aligned zero-sized member first or last raises the record's
// alignment without holding a byte. A condition that does not fold reports
// its compile_error too, so every line below is checked.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error

struct Marker {}
struct Two { var a: Marker; var b: Marker }
struct Tagged { var a: Marker; var b: Marker; var x: u8 }
struct Mixed { var m1: Marker; var k: u64; var m2: Marker; var t: Two; var z: [Marker; 9] }
struct Al { var x: u8; var pad: [u64; 0] }
struct Aligned { var z: [u64; 0]; var x: u8 }

fn main() -> i32 {
    eval if sizeof Two != 0 || offsetof Two.b != 0 { compile_error!("Two") }
    eval if sizeof Tagged != 1 || offsetof Tagged.b != 0 || offsetof Tagged.x != 0 { compile_error!("Tagged") }
    eval if sizeof Mixed != 8 || alignof Mixed != 8 { compile_error!("Mixed size") }
    eval if offsetof Mixed.m1 != 0 || offsetof Mixed.k != 0 { compile_error!("Mixed k") }
    eval if offsetof Mixed.m2 != 8 || offsetof Mixed.t != 8 || offsetof Mixed.z != 8 { compile_error!("Mixed end") }
    eval if sizeof Al != 8 || alignof Al != 8 || offsetof Al.x != 0 || offsetof Al.pad != 8 { compile_error!("Al") }
    eval if sizeof Aligned != 8 || alignof Aligned != 8 || offsetof Aligned.z != 0 || offsetof Aligned.x != 0 { compile_error!("Aligned") }
    return 0
}
