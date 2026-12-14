// `p - q` in a generic body whose pointee only an instance decides: SC404E
// at each instance where the pointee is zero-sized, reported at the use
// that made the instance, with a note at the difference. An instance with a
// sized pointee is fine, and so is a body that only steps the pointer.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC404E

struct Marker {}
struct Two { var a: Marker; var b: Marker }

fn <T> dist(p: unsafe *T, q: unsafe *T) -> isize {
    // CHECK-DAG: zst_instance_diff.k:[[@LINE+1]]:{{[0-9]+}}: note [{{.*}}]: the difference is taken here
    return p - q
}

fn <T> step(p: unsafe *T, n: usize) -> unsafe *T { return p + n }

fn main() -> i32 {
    var a: [Marker; 2]
    var t: [Two; 2]
    var x: [u32; 2] = [1, 2]
    unsafe {
        var unsafe *pu = &x[0] as unsafe *u32
        var d = dist(pu, pu)
        var unsafe *pm = &a[0] as unsafe *Marker
        // CHECK-DAG: zst_instance_diff.k:[[@LINE+1]]:{{[0-9]+}}: error [SC404E]: a pointer difference counts pointees, and 'unsafe *Marker' points to a zero-sized type
        var e = dist(pm, pm)
        var unsafe *pt = &t[0] as unsafe *Two
        // CHECK-DAG: zst_instance_diff.k:[[@LINE+1]]:{{[0-9]+}}: error [SC404E]: {{.*}}'unsafe *Two'
        var f = dist(pt, pt)
        var unsafe *g = step(pm, 1)
    }
    return 0
}
