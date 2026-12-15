// A plain binder over array elements is read-only: the element is borrowed,
// since an array is not copyable. A write through it, a written array type,
// and a write in a generic body over arrays of T are each refused.

fn <T> clear(const a: [[T; 2]], const z: T) {
    for r in a {
        r[0] = z
    }
}

fn main() -> i32 {
    var a: [[i32; 2]; 2] = [[1, 2], [3, 4]]
    for r in a {
        r[0] = 5
    }

    var n: i32 = 0
    for r: [i32; 2] in a {
        n += r[0]
    }

    return n
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: array_elements_err.k:7:9: error [SC071E]: cannot assign to an element of 'r': 'r' borrows its element
// CHECK-DAG: array_elements_err.k:14:9: error [SC071E]: cannot assign to an element of 'r': 'r' borrows its element
// CHECK-DAG: note {{.*}}: the binder 'r' borrows its element in place, read-only, because '[i32; 2]' cannot be copied
// CHECK-DAG: array_elements_err.k:18:9: error [SC083E]: an array is not copyable; drop the written type and 'r' borrows the element, or bind '*r' to point at it
