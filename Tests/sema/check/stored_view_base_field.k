// A base's constructor and a field's initializer keep what they are handed in
// the object, past their statement: a view of a temporary is an error there.
// A copy, a literal and a base that only reads the view are fine.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string) {
        self.s = s
    }
}

class Der derives Kept {
    fn Der(self) {
        Kept::Kept(self, mk().trim())
    }
}

class Fine derives Kept {
    fn Fine(self) {
        Kept::Kept(self, mk().trim().copy())
    }
}

class Holds {
    pub var s: string = mk().trim()
    pub var t: string = mk().trim().copy()
    pub var u: string = "text"

    fn Holds(self) { }
}

class Reads {
    pub var n: usize

    fn Reads(self, s: string, k: usize) {
        self.n = s.size() + k
    }
}

class Counts derives Reads {
    fn Counts(self) {
        Reads::Reads(self, mk().trim(), 1)
    }
}

fn main() -> i32 {
    var c = Counts()
    var d = Der()
    var f = Fine()
    var h = Holds()
    return (c.n + d.s.size() + f.s.size() + h.s.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: stored_view_base_field.k:20:26: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK: stored_view_base_field.k:31:25: error [SC484E]: a string view that borrows a temporary initializes field 's', but the temporary is destroyed at the end of the statement
