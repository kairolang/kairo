// RUN: %kfmt --stdout %s | diff -u %s -
// RUN: %kfmt --check %s
//
// A cast keeps the attributes on its target type, and the qualifiers after
// them.

fn f(a: unsafe fn(i32)) {
    var d = unsafe (a as @unwind(never) unsafe fn(i32))
}
