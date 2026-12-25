// A variable with static storage and no initializer, whose default keeps a view
// of a temporary, is an error where it is declared, also when it is assigned a
// whole value before the next line reads it: a closure or another function may
// read it first. A local of the same type is fine there.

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

class Plain {
    pub var k: Kept
}

var global: Plain

fn once() -> usize {
    static st:    Plain
    static whole: Plain = Plain { k: Kept("whole") }
    const  early        = fn () -> usize { return st.k.s.size() }
    var    n            = early()
    st = Plain { k: Kept("x") }
    return n + st.k.s.size() + whole.k.s.size()
}

fn local() -> usize {
    var a: Plain
    a = Plain { k: Kept("x") }
    return a.k.s.size()
}

fn main() -> i32 {
    global = Plain { k: Kept("y") }
    return (once() + local() + global.k.s.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: stored_default_view_static.k:23:5: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_static.k:26:12: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_static.k:14:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: note [{{.*}}]: give 'st' its value where it is declared
