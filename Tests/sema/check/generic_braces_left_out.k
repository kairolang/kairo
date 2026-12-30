// Braces in a generic body that leave out a field whose type is a parameter
// are judged at each instance. A `const` field, or a field of a class with a
// constructor, needs a default there; a `var` field may stay unset until it is
// read. An instance whose argument has a default is accepted

struct <T> Box { const f: T  var x: i32 }
struct <T> Made {
    var f: T
    var x: i32
    fn Made(self, f: T) { self.f = f; self.x = 0 }
}
struct <T> Cell { var v: T  var x: i32 }

fn <T> boxed(t: T) -> Box<T> { return Box<T> { x: 1 } }
fn <T> made(t: T) -> Made<T> { return Made<T> { x: 1 } }
fn <T> unread(t: T) -> i32 {
    var c = Cell<T> { x: 1 }
    return c.x
}
fn <T> set(t: T) -> Cell<T> {
    var c = Cell<T> { x: 1 }
    c.v = t
    return c
}

fn main() -> i32 {
    var n = 3
    boxed(n)
    made(n)
    unread(true)
    unread(&n)
    set(true)
    set(&n)
    boxed(&n)
    // CHECK: generic_braces_left_out.k:[[@LINE-1]]:5: error [SC371E]: this initializer leaves out field 'f' of 'Box<*i32>', which then needs a default, and '*i32' is a safe pointer, which is never null, so it has no default
    // CHECK: generic_braces_left_out.k:14:{{[0-9]+}}: note {{.*}}: the braces are written here
    boxed(true)
    // CHECK: generic_braces_left_out.k:[[@LINE-1]]:5: error [SC371E]: this initializer leaves out field 'f' of 'Box<bool>'
    made(&n)
    // CHECK: generic_braces_left_out.k:[[@LINE-1]]:5: error [SC371E]: this initializer leaves out field 'f' of 'Made<*i32>'
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
