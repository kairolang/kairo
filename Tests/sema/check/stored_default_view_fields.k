// A constructor is asked about each field on its own: the one it leaves out
// takes the defaults of the field's type, the one it sets does not. One that
// calls a method, or hands `self` on, may set any.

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

class Pair {
    pub var a: Kept
    pub var b: Kept
    pub var n: i32

    fn Pair(self) {
        self.n = 1
        self.a = Kept("a")
    }

    fn Pair(self, n: i32) {
        self.b = Kept("b")
        self.n = n
        self.a = Kept("a")
    }

    fn Pair(self, n: i64) {
        self.n = n as i32
        self.fill()
    }

    fn fill(self) {
        self.a = Kept("a")
        self.b = Kept("b")
    }
}

fn main() -> i32 {
    var p = Pair()
    var q = Pair(1 as i32)
    var r = Pair(1 as i64)
    return p.n + q.n + r.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: stored_default_view_fields.k:23:8: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK: stored_default_view_fields.k:20:9: note [{{.*}}]: field 'b' is built here with no arguments, and its default 's' is a view of a temporary
