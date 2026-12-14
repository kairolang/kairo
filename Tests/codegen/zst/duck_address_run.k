// In a `: type` body a member only the instance resolves has no
// declaration: when the instance's member is a zero-sized field, its
// address is still the record's address plus its offsetof.

struct Marker { }
struct Al { var x: u8; var pad: [u64; 0] }
struct Mixed { var m1: Marker; var k: u64; var m2: Marker }

fn <T: type> pad_at(r: *T) -> unsafe *u8 = &r->pad as unsafe *u8
fn <T: type> m2_at(r: *T) -> unsafe *u8 = (unsafe &r->m2) as unsafe *u8
fn <T: type> k_at(r: *T) -> unsafe *u8 = &r->k as unsafe *u8

fn main() -> i32 {
    var a = Al { x: 1 }
    if (pad_at(&a) as usize) - (&a as usize) != (offsetof Al.pad) {
        return 1
    }

    var m = Mixed { k: 7 }
    if (m2_at(&m) as usize) - (&m as usize) != (offsetof Mixed.m2) || (offsetof Mixed.m2) != 8 {
        return 2
    }

    if (k_at(&m) as usize) - (&m as usize) != (offsetof Mixed.k) {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
