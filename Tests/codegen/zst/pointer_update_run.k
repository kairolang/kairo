// Updating a pointer to a zero-sized type in place steps by 0 as well:
// p += n, p -= n, ++p, --p, p++ and p-- leave p where it is, still
// evaluating n, and a postfix form yields that same p. In a generic body
// the step is the instance's: 0 for a zero-sized pointee, the element
// elsewhere.

struct Marker {}

var steps: i32 = 0
fn n_of(n: usize) -> usize { steps += 1; return n }

fn <T> bump(p: unsafe *T) -> unsafe *T {
    var unsafe *q = p
    ++q
    q += 1
    q++
    return q
}

fn <T> back(p: unsafe *T) -> unsafe *T {
    var unsafe *q = p
    --q
    q -= 1
    return q
}

fn main() -> i32 {
    var a: [Marker; 4]
    var unsafe *p = unsafe (&a[0] as unsafe *Marker)
    var unsafe *q = p
    q += n_of(3)
    q -= n_of(2)
    if q != p || steps != 2 { return 1 }
    ++q
    --q
    var unsafe *r = q++
    var unsafe *s = q--
    if q != p || r != p || s != p { return 2 }
    if bump(p) != p || back(p) != p { return 3 }

    var x: [u64; 4] = [1, 2, 3, 4]
    var unsafe *pu = unsafe (&x[0] as unsafe *u64)
    var unsafe *e = bump(pu)
    if *e != 4 || *back(e) != 2 { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
