// A method of an `atomic T` in a generic body is judged for each T the body is
// used with, where that use is: its clause, and what moves a pointer. A branch
// of an `eval if` counts only where it is taken. An `atomic T` written in the
// generic is an error of its own.

fn <T> add(p: *atomic T, v: T) {
    p->fetch_add(v)
}

fn <T> mask(p: *atomic T, v: T) {
    p->fetch_and(v)
}

fn <T> step(p: *(atomic unsafe *T), n: isize) {
    p->fetch_add(n)
}

fn <T> through(p: *atomic T, v: T) {
    add(p, v)
}

fn <T> chosen(p: *atomic T, v: T) {
    eval if T impl Add {
        p->fetch_add(v)
    }
}

fn <T> taken(p: *atomic T, v: T) {
    eval if T impl Add {
        p->fetch_or(v)
    }
}

class <T> Cell {
    pub var n: atomic T

    pub fn Cell(self, v: T) {
        self.n = v
    }

    pub fn bump(self, v: T) {
        self.n.fetch_add(v)
    }
}

fn refused(p: *(atomic *i64), x: *i64, f: *atomic f64, v: *(atomic unsafe *void)) {
    add(p, x)
    mask(f, 1.0)
    step(v, 1)
    taken(f, 1.0)
}

fn refused_below(p: *(atomic *i32), x: *i32) {
    through(p, x)
}

fn refused_member(x: *u8) {
    var c = Cell<*u8>(x)
}

fn accepted(n: *atomic i64, f: *atomic f64, b: *atomic bool, p: *(atomic *i64), x: *i64) {
    add(n, 1)
    add(f, 1.0)
    through(n, 1)
    mask(n, 1)
    mask(b, true)
    chosen(n, 1)
    chosen(p, x)
    taken(n, 1)
    var c = Cell<i64>(1)
    c.bump(1)
}

fn elements(p: *(atomic unsafe *i64)) {
    step(p, 1)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: method_instance.k:6:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:10:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:14:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:18:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:22:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:28:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:35:{{[0-9]+}}: error [SC508E]: {{.*}}depends on a type parameter
// CHECK-DAG: method_instance.k:47:5: error [SC515E]: 'fetch_add' moves an 'atomic *i64' by a count of elements, an 'isize', not by a '*i64'
// CHECK-DAG: method_instance.k:7:5: note [{{.*}}]: 'add<*i64>' calls it here
// CHECK-DAG: method_instance.k:48:5: error [SC153E]: 'fetch_and' cannot be called on 'atomic f64': its 'requires' clause does not hold
// CHECK-DAG: method_instance.k:11:5: note [{{.*}}]: 'mask<f64>' calls it here
// CHECK-DAG: method_instance.k:49:5: error [SC515E]: 'fetch_add' moves a pointer by elements, and an 'atomic {{.*}}void' has none of a known size
// CHECK-DAG: method_instance.k:50:5: error [SC153E]: 'fetch_or' cannot be called on 'atomic f64': its 'requires' clause does not hold
// CHECK-DAG: method_instance.k:54:5: error [SC515E]: 'fetch_add' moves an 'atomic *i32' by a count of elements, an 'isize', not by a '*i32'
// CHECK-DAG: method_instance.k:19:5: note [{{.*}}]: in instantiation of 'add<*i32>' required here
// CHECK-DAG: method_instance.k:58:{{[0-9]+}}: error [SC515E]: 'fetch_add' moves an 'atomic *u8' by a count of elements, an 'isize', not by a '*u8'
