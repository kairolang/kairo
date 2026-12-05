// A temporary vector (`make_vec()`, `mk_box().items`) viewed as a slice
// dies at the end of the full-expression, and its buffer with it. A view
// that outlives it is SC082E: a variable's initializer, an assignment, a
// return, a field value. As an argument it is fine, and so is a view of a
// named vector.

struct H {
    var v: [i32;]
}

struct Box {
    var items: [i32]
}

fn make_vec() -> [i32] {
    return [1, 2, 3]
}

fn mk_box() -> Box {
    return Box { items: [4, 5] }
}

fn sum(xs: [i32;]) -> i32 {
    return xs[0]
}

fn esc() -> [i32;] {
    return make_vec()
}

fn main() {
    var s: [i32;] = make_vec()
    s = make_vec()
    var h            = H { v: make_vec() }
    var f:    [i32;] = mk_box().items
    var keep: [i32]  = make_vec()
    var view: [i32;] = keep
    view = keep
    var n             = sum(make_vec())
    var ok            = n == 1
    var mixed: [i32;] = if ok => (keep) else => make_vec()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// CHECK-DAG: temp_vector_view_escape_errors.k:28:12: error [SC082E]: a view of a temporary vector returned from a function would outlive the vector; keep the vector in a 'var' that outlives the view, or use '[T]' to own the elements
// CHECK-DAG: temp_vector_view_escape_errors.k:32:21: error [SC082E]: a view of a temporary vector used to initialize a variable would outlive the vector; {{.*}}
// CHECK-DAG: temp_vector_view_escape_errors.k:33:9: error [SC082E]: a view of a temporary vector assigned to a slice would outlive the vector; {{.*}}
// CHECK-DAG: temp_vector_view_escape_errors.k:34:31: error [SC082E]: a view of a temporary vector stored in a field would outlive the vector; {{.*}}
// CHECK-DAG: temp_vector_view_escape_errors.k:35:24: error [SC082E]: a view of a temporary vector used to initialize a variable would outlive the vector; {{.*}}
// CHECK-DAG: temp_vector_view_escape_errors.k:41:25: error [SC082E]: a view of a temporary vector used to initialize a variable would outlive the vector; {{.*}}
// COUNT: 6
