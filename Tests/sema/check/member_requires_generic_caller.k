// A call of a member whose `requires` clause names its record's parameter,
// made in a generic body through a receiver typed by the body's own
// parameter (`b->get()` with `b: *Box<U>`), is checked against the body's
// bounds where it is written: R051E for an unbounded parameter (fix-it
// adding the bound), R025E for one bounded by something else. A bound, a
// deriving interface, the caller's own clause or the clause of the member
// making the call grants it; an `eval if` does not.

interface Loud {
    fn shout(const self) -> i32
}

interface Louder derives Loud {
    fn yell(const self) -> i32
}

interface Quiet {
    fn hush(const self) -> i32
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn get(self) -> i32 requires T impl Loud {
        return self.v.shout()
    }

    pub fn twice(self) -> i32 requires T impl Loud {
        return self.get() + self.get()
    }

    pub fn plain(self) -> i32 {
        return self.get()
    }

    pub fn <W> with(self, w: *Box<W>) -> i32 {
        return w->get()
    }

    pub fn <W impl Loud> with_ok(self, w: *Box<W>) -> i32 {
        return w->get()
    }
}

fn <U> unbounded(b: *Box<U>) -> i32 {
    return b->get()
}

fn <U impl Quiet> other(b: *Box<U>) -> i32 {
    return b->get()
}

fn <U impl Loud> bounded(b: *Box<U>) -> i32 {
    return b->get()
}

fn <U impl Louder> refined(b: *Box<U>) -> i32 {
    return b->get()
}

fn <U> clause(b: *Box<U>) -> i32 requires U impl Loud {
    return b->get()
}

fn <U> guarded(b: *Box<U>) -> i32 {
    eval if U impl Loud {
        return b->get()
    }

    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: member_requires_generic_caller.k:36:16: error [R051E]: 'get' needs 'T' to implement 'Loud'
// CHECK-DAG: member_requires_generic_caller.k:40:16: error [R051E]: 'get' needs 'W' to implement 'Loud'
// CHECK-DAG: member_requires_generic_caller.k:49:12: error [R051E]: 'get' needs 'U' to implement 'Loud'
// CHECK-DAG: fix-it:{{.*}}{48:6-48:6}:" impl Loud"
// CHECK-DAG: member_requires_generic_caller.k:27:38: note [I900N]: required by this bound
// CHECK-DAG: member_requires_generic_caller.k:53:12: error [R025E]: 'get' needs 'U' to implement 'Loud'; none of the bounds of 'U' does
// CHECK-DAG: member_requires_generic_caller.k:70:16: error [R051E]: 'get' needs 'U' to implement 'Loud'
