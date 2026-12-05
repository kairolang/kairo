// An array field of a temporary (`mk().arr`) viewed as a slice dies at the
// end of the full-expression. A view of one that outlives it is SC082E: a
// variable's initializer, a return, a field value, an assignment. As an
// argument or an operand it is fine, and so is a view of a named array or
// of an if-expression whose every arm is one.

struct S {
    var arr: [i32; 2]
}

struct H {
    var v: [const i32;]
}

fn mk() -> S {
    return S { arr: [1, 2] }
}

fn sum(xs: [const i32;]) -> i32 {
    return xs[0]
}

fn esc() -> [const i32;] {
    return mk().arr
}

fn main() {
    var t: [const i32;] = mk().arr
    var h               = H { v: mk().arr }
    var a: [i32; 2]     = [5, 6]
    var s: [const i32;] = a
    s = mk().arr
    var n                   = sum(mk().arr)
    var ok                  = mk().arr == a
    var b:     [i32; 2]     = [7, 8]
    var named: [const i32;] = if ok => (a) else => b
    var mixed: [const i32;] = if ok => (a) else => mk().arr
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// CHECK-DAG: temp_array_view_escape_errors.k:24:12: error [SC082E]: a view of a temporary array returned from a function would outlive the array; keep the array in a 'var' that outlives the view, or use '[T]' to own the elements
// CHECK-DAG: temp_array_view_escape_errors.k:28:27: error [SC082E]: a view of a temporary array used to initialize a variable would outlive the array; {{.*}}
// CHECK-DAG: temp_array_view_escape_errors.k:29:34: error [SC082E]: a view of a temporary array stored in a field would outlive the array; {{.*}}
// CHECK-DAG: temp_array_view_escape_errors.k:32:9: error [SC082E]: a view of a temporary array assigned to a slice would outlive the array; {{.*}}
// CHECK-DAG: temp_array_view_escape_errors.k:37:31: error [SC082E]: a view of a temporary array used to initialize a variable would outlive the array; {{.*}}
// COUNT: 5
