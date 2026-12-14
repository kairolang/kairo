// A stored field after an over-aligned zero-sized field, in a record the
// compiler keeps in declared order, is placed at its offset: no error for a
// record Sema lays out, nor for a generic record whose run of zero-sized
// fields is zero-sized in every instance. SC442E is left for a generic
// instance where a field typed by a parameter is zero-sized and over-aligned
// there: the record's one definition cannot give the next field an
// alignment that holds in every instance. Reported at the use that made it.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC442E

class Keep {
    var v: u8 = 0
    fn op finally(self) { }
}

struct NR { var x: u8; var pad: [u64; 0]; var y: Keep }
struct <T> G { var x: u8; var z: [T; 0]; var y: u8 }

// zero-sized, aligned to 8
struct Al0 { var z: [u64; 0] }
// CHECK-DAG: zst_next_field.k:[[@LINE+2]]:{{[0-9]+}}: note [SC442N]: 'm' is zero-sized and aligned to 8
// CHECK-DAG: zst_next_field.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: 'y' is declared here
struct <T> M { var x: u8; var m: T; var y: u8 }

fn main() -> i32 {
    var n = NR { x: 1 }
    var g = G<u64> { x: 1, y: 2 }
    var h = G<u8> { x: 1, y: 2 }
    // CHECK-DAG: zst_next_field.k:[[@LINE+2]]:{{[0-9]+}}: error [SC442E]: 'y' in 'M<Al0>' is at offset 8, but the backend stores it at offset 1: the zero-sized field 'm' before it is aligned to 8 and does not move the field after it
    // CHECK-DAG: note [I900N]: put 'm' last, or give 'y' '@align(8)'
    var a = M<Al0> { x: 1, y: 2 }
    // not zero-sized here: nothing to place
    var b = M<u64> { x: 1, y: 2 }
    return 0
}
