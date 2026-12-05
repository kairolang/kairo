// Generic bodies whose bounds grant a member's `requires` clause call it:
// through a bound, an interface that derives it, the caller's own clause,
// a generic method's bound, and the clause of the member making the call.
// Each builds and runs.

interface Loud {
    fn shout(const self) -> i32
}

interface Louder derives Loud {
    fn yell(const self) -> i32
}

class Bell impl Louder {
    pub var n: i32
    pub fn Bell(self, n: i32) {
        self.n = n
    }

    pub fn shout(const self) -> i32 = self.n
    pub fn yell(const self) -> i32 = self.n * 2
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

    pub fn <W impl Loud> with(self, w: *Box<W>) -> i32 {
        return w->get()
    }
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

fn main() -> i32 {
    var b = Box<Bell>(Bell(3))
    var i = Box<i32>(0)
    // 3 + 3 + 3 + 6 + 3 = 18
    return bounded(&b) + refined(&b) + clause(&b) + b.twice() + i.with(&b)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 18
