// A method that builds an object whose constructor keeps that object in a
// static, or stores an argument in it, keeps nothing of its own receiver.

static last: *R? = &null
static mine: *M? = &null

class S {
    var n: i32 = 3
}

class R {
    var v: i32 = 7

    fn R(self) {
        last = &self
    }
}

class H {
    var p: *S

    fn H(self, p: *S) {
        self.p = p
    }

    fn n(const self) -> i32 {
        return self.p->n
    }
}

class M {
    var k: i32 = 1

    fn M(self) { }

    fn builds(const self) -> i32 {
        var a = R()
        return a.v
    }

    fn reads(self, p: *S) -> i32 {
        var h = H(p)
        return h.n()
    }

    fn builds_and_keeps(self) {
        var a = R()
        mine = &self
        a.v  = 2
    }
}

fn temporary() -> i32 {
    return M().builds()
}

fn local() -> i32 {
    var m = M()
    return m.builds()
}

fn by_value(m: M) -> i32 {
    return m.builds()
}

fn inner_block() -> i32 {
    var m = M()
    var r = 0
    {
        var s = S()
        r = m.reads(&s)
    }

    return r + m.k
}

fn kept() {
    var m = M()
    m.builds_and_keeps()
}

fn main() -> i32 {
    return temporary() + local() + by_value(M()) + inner_block()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: built_object_kept_in_static.k:79:5: error [SC484E]: a reference that borrows 'm' is stored by 'builds_and_keeps' past the call, but 'm' is destroyed at the end of its block
