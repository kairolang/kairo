// Generic bodies whose bounds grant the clause of a member reached through
// an operator use it: an extension's `op ==`, `op in` and `op +`, a
// member's own `op <`, `op []` and `op []=`, and a slice's `op as` to a
// vector, through a bound or the caller's own clause. Each builds and runs.

interface Loud {
    fn shout(const self) -> i32
}

class Bell impl Loud {
    pub var n: i32
    pub fn Bell(self, n: i32) {
        self.n = n
    }

    pub fn shout(const self) -> i32 = self.n
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

extend <T impl Eq> Box<T> {
    pub fn op == (const self, const o: Box<T>) -> bool {
        return self.v == o.v
    }

    pub fn op in (const self, const x: T) -> bool {
        return self.v == x
    }
}

extend <T impl Loud> Box<T> {
    pub fn op + (const self, const o: Box<T>) -> i32 {
        return self.v.shout() + o.v.shout()
    }
}

class <T> Cell {
    pub var v: T
    pub fn Cell(self, v: T) {
        self.v = v
    }

    pub fn op < (const self, const o: Cell<T>) -> bool requires T impl Loud {
        return self.v.shout() < o.v.shout()
    }

    pub fn op [] (const self, i: usize) -> i32 requires T impl Loud {
        return self.v.shout()
    }

    pub fn op []= (self, i: usize, x: T) requires T impl Loud {
        self.v = x
    }
}

fn <E impl Eq> eq(const a: Box<E>, const b: Box<E>) -> bool {
    return a == b && !(a != b) && a.v in b
}

fn <E> eq_clause(const a: Box<E>, const b: Box<E>) -> bool requires E impl Eq {
    return a == b
}

fn <E impl Loud> loud(c: Cell<E>, const a: Box<E>, x: E) -> i32 {
    c[0] = x
    if c < c {
        return 100
    }

    return c[0] + (a + a)
}

fn <E impl Copyable> to_vector(s: [E;]) -> [E] {
    return s as [E]
}

fn main() -> i32 {
    var a = Box<i32>(4)
    var b = Box<i32>(4)
    if !eq(a, b) || !eq_clause(a, b) {
        return 1
    }

    var arr: [i32; 3] = [1, 2, 3]
    var s:   [i32;]   = arr
    var v:   [i32]    = to_vector(s)
    // 5 + (2 + 2) + 3 = 12
    return loud(Cell<Bell>(Bell(1)), Box<Bell>(Bell(2)), Bell(5)) + v.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 12
