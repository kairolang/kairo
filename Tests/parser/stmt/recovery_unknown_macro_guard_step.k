// A `where` guard of a match arm and the update clause of an indexed
// `for` that are only a use of an unknown macro: the preprocessor reports
// R013E once and the arm or loop is kept, its block parsed in place. Each
// block here is over 128 tokens long, past where a resync after a dropped
// head stops, so a block cut there would leave the rest of the function
// parsed one level out, with follow-on errors.

struct Counter {
    var n: i32
}

extend Counter {
    pub fn guarded(const self) -> i32 {
        var n: i32 = 0
        match self.n {
            case 1 where nope_guard!(self.n) {
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
                n = n + 1
            } case _ { }
        }

        return n
    }

    pub fn stepped(const self) -> i32 {
        var n: i32 = 0
        for var i: i32 = 0; i < self.n; nope_step!(i) {
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
        }

        return n
    }

    pub fn get(const self) -> i32 {
        return self.n
    }
}

fn after(c: Counter) -> i32 {
    return c.get()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: recovery_unknown_macro_guard_step.k:16:26: error [R013E]: unknown macro 'nope_guard!'
// CHECK: recovery_unknown_macro_guard_step.k:55:41: error [R013E]: unknown macro 'nope_step!'
