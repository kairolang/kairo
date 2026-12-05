// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="'_' redefined"
//
// A file-scope `var _ = e` binds no name (variables.mdx, Discards), in a
// script as in a body: two of them are no redefinition, and reading or
// assigning `_` after them is an undeclared name, in the top-level code
// and in a function of the file. Two file-scope `x` are still R029E with
// the rename fix-it.

fn num(i: i32) -> i32 { return i }

var _ = num(1)
var _ = num(2)
const _ = num(3)

fn read() -> i32 {
    // CHECK-DAG: nameres_discard_global_errors.k:[[@LINE+1]]:12: error [R020E]: use of undeclared identifier '_'
    return _
}

// CHECK-DAG: nameres_discard_global_errors.k:[[@LINE+1]]:9: error [R020E]: use of undeclared identifier '_'
var y = _
// CHECK-DAG: nameres_discard_global_errors.k:[[@LINE+1]]:1: error [R020E]: use of undeclared identifier '_'
_ = 4

var x = num(5)
// CHECK-DAG: nameres_discard_global_errors.k:[[@LINE+1]]:1: error [R029E]: 'x' redefined
var x = num(6)
