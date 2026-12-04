class Plain {
    eval K: usize = 4
}

class <T> Box {
    eval K: usize = 4
}

fn main() -> i32 {
    var a: [i32; Plain<i32>::K + 1]
    var b: [i32; Box<i32, i64>::K]
    var c: [i32; Box<i64>::K]
    var d: [i32; Plain::K]
    return 0
}

// An eval constant that folds to a number in an array length still has the
// generic argument list written on its path checked: on a record with no
// generic parameters (line 10, inside arithmetic) and with too many
// arguments (line 11), R032E as on a call's path. `Box<i64>::K` (line 12)
// and `Plain::K` (line 13) are fine.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: folded_path_list_checked.k:10:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: folded_path_list_checked.k:11:{{[0-9]+}}: error [R032E]: 'Box'

// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-2: error [
// COUNT-NOT: error [
