// A local registered in a static and taken back out before its block
// ends, and one whose destructor takes itself back out.

static keep:   *S?     = &null
static keep_g: *Guard? = &null

class S {
    var n: i32 = 1

    fn reg(self) {
        keep = &self
    }

    fn unreg(self) {
        keep = &null
    }
}

class Guard {
    var n: i32 = 1

    fn Guard(self) { }

    @move fn Guard(self, other: Self) = default

    fn arm(self) {
        keep_g = &self
    }

    fn op finally(self) {
        keep_g = &null
    }
}

fn read() -> i32 {
    var *p? = keep
    if p == &null {
        return 0
    }

    return p->n
}

fn read_g() -> i32 {
    var *p? = keep_g
    if p == &null {
        return 0
    }

    return p->n
}

fn used() -> i32 {
    var s = S()
    s.n = 4
    s.reg()
    var r = read()
    s.unreg()
    return r
}

fn guarded() -> i32 {
    var g = Guard()
    g.n = 5
    g.arm()
    return read_g()
}

fn main() -> i32 {
    return used() + guarded() + read() + read_g()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 9
