// A generic loop body that changes its binder: at an instance whose element
// is an array the binder borrows, so the instance is refused; where the
// element can be copied the binder is a copy and the write is fine.

fn <T> touch(@inout x: T) { }

fn <T> touch_all(const a: [T]) {
    for x in a {
        touch(&x)
    }
}

fn main() -> i32 {
    var nums: [i32] = [1, 2]
    touch_all(nums)
    var rows: [[i32; 2]] = [[1, 2], [3, 4]]
    touch_all(rows)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: array_elements_instance_err.k:17:5: error [SC071E]: cannot change 'x' in 'touch_all<[i32; 2]>': it borrows its element, because '[i32; 2]' cannot be copied
