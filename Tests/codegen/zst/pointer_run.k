// A pointer to a zero-sized type steps by 0: p + n, p - n and p[n]
// are p, and the step is still evaluated. A generic body steps by 0 in an
// instance where the pointee is zero-sized and by the element elsewhere.

struct Marker {}

var steps: i32 = 0
fn n_of(n: usize) -> usize { steps += 1; return n }

fn <T> step(p: unsafe *T, n: usize) -> unsafe *T { return p + n }
fn <T> at(p: unsafe *T, n: usize) -> T { return p[n] }

fn main() -> i32 {
    var a: [Marker; 4]
    var p: unsafe *Marker = unsafe (&a[0] as unsafe *Marker)
    var unsafe *q = p + n_of(3)
    var unsafe *s = q - n_of(1)
    var m = p[n_of(9)]
    if p != q || p != s || steps != 3 { return 1 }
    if step(p, 5) != p { return 2 }

    var x: [u64; 2] = [1, 2]
    var unsafe *pu = unsafe (&x[0] as unsafe *u64)
    if *step(pu, 1) != 2 || at(pu, 1) != 2 { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
