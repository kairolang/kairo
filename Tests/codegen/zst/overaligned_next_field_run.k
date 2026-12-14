// A field after an over-aligned zero-sized field: its offsetof and its
// address agree, in a record that is not reordered (a field with a
// destructor) and in a generic instance.

class Keep {
    var v: u8 = 0
    fn op finally(self) { }
}

struct NR { var x: u8; var pad: [u64; 0]; var y: Keep }
struct <T> G { var x: u8; var z: [T; 0]; var y: u8 }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    var n = NR { x: 1 }
    if off(n, &n.y as usize) != (offsetof NR.y) || off(n, &n.pad as usize) != (offsetof NR.pad) {
        return 1
    }

    var g = G<u64> { x: 1, y: 2 }
    if off(g, &g.y as usize) != (offsetof G<u64>.y)
        || off(g, &g.z as usize) != (offsetof G<u64>.z) {
        return 2
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
