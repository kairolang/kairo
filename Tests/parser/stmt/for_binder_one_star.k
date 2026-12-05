// A `for ... in` or destructuring binder takes one `*`: the star makes the
// binder point at the element. More stars are S058E. A C-style header
// that writes a binder-looking `*x: T` is a declaration and is reported
// once, in the declaration's words.

fn main() -> i32 {
    var xs = [1, 2, 3]
    for **x in xs { }
    var t = (1, 2)
    var (unsafe **a, b) = t
    var *p = &xs[0]
    var n = 0
    for var *y: *i32 = p; n < 1; n += 1 { }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="but the binding also annotates"
// CHECK: for_binder_one_star.k:8:9: error [S058E]: '**x': the pointer shorthand of a binding takes one '*'
// CHECK: for_binder_one_star.k:10:10: error [S058E]: 'unsafe **a': the pointer shorthand of a binding takes one '*'
// CHECK: for_binder_one_star.k:13:13: error [S058E]: '*y' states that the binding is a pointer, but the declaration also annotates its type; drop the '*'
// CHECK-NEXT: fix-it:{{.*}}:{13:13-13:14}:""
// CHECK-NOT: for_binder_one_star.k:13:{{.*}}S058E
