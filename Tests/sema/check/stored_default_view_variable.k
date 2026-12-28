// A variable with no initializer is built where it is declared, with the
// defaults of its fields. One that keeps a view of a temporary is an error
// there when it is read before a value is assigned, and the message says what
// is built, by which default, and where it is read.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

class Holds {
    pub var k: Kept
}

fn main() -> i32 {
    var x: Holds
    var n        = x.k.s.size()
    x = Holds { k: Kept("x") }
    return (x.k.s.size() + n) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error @"
// CHECK: error @ {{.*}}stored_default_view_variable.k:24:9
// CHECK-DAG: a string view that borrows a temporary is stored by 'Kept' past the call
// CHECK-DAG: 'x' is built here with its defaults
// CHECK-DAG: note @ {{.*}}stored_default_view_variable.k:14:31
// CHECK-DAG: this default is a view of a temporary
// CHECK-DAG: note @ {{.*}}stored_default_view_variable.k:20:9
// CHECK-DAG: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: note @ {{.*}}stored_default_view_variable.k:25:20
// CHECK-DAG: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: give 'x' its value where it is declared
