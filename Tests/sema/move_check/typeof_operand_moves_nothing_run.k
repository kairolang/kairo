// The operand of `typeof` is never evaluated: a by-value call in it moves
// nothing, so the local is still readable afterwards. It is still read
// there, which delayed_init_never_assigned.k pins.

class S {
    pub var v: i32
    pub fn S(self, v: i32) {
        self.v = v
    }

    @move fn S(self, other: Self) = default
}

fn take(s: S) -> i32 {
    return s.v
}

fn main() -> i32 {
    var s = S(3)
    var n: typeof(take(s)) = 5
    var m = sizeof(typeof(take(s)))
    eval if typeof(take(s)) == i32 { }
    return n + s.v + (m as i32) - 4
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 8
