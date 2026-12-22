// `f(x)` on a value whose `op ()` panics is a call that may panic, however the
// value is written: a local, a call's result, a field. It is unhandled with no
// handler, caught by a `try`, and propagated by a `panic` function; a set that
// names the class's parameter is read at the value's own arguments.

struct Bad {
    var c: i32
}

class Own {
    pub var n: i32
    pub fn Own(self, n: i32) {
        self.n = n
    }

    pub fn op ()(const self, k: i32) panic(Bad) -> i32 {
        if k > 5 {
            panic Bad { c: self.n }
        }

        return self.n + k
    }
}

class <E> Fails {
    pub var e: E
    pub fn Fails(self, e: E) {
        self.e = e
    }

    pub fn op ()(const self) panic(E) {
        panic self.e
    }
}

struct Holds {
    var f: Own = Own(1)
}

fn make(n: i32) -> Own {
    return Own(n)
}

fn pass(k: i32) panic(Bad) -> i32 {
    var f = Own(20)
    return f(k) + make(1)(k)
}

fn caught(k: i32) -> i32 {
    var h = Holds { f: Own(30) }
    try {
        return h.f(k)
    } catch b: Bad {
        return b.c + 1
    }
}

fn generic_set() -> i32 {
    var f = Fails(Bad { c: 4 })
    try {
        f()
    } catch b: Bad {
        return b.c
    }

    return 0
}

eval if defined!(UNHANDLED) {
    fn local() {
        var f = Own(1)
        f(9)
    }

    fn result() -> i32 {
        return make(1)(9)
    }

    fn field(const h: Holds) -> i32 {
        return h.f(9)
    }

    fn parameter() {
        Fails(Bad { c: 1 })()
    }
}

fn main() -> i32 {
    var n = caught(1) + caught(9) + generic_set() // 31 + 31 + 4
    try {
        n += pass(2) // 22 + 3
        n += pass(6) * 100
    } catch b: Bad {
        n += b.c // 20
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe || test $? -eq 111
// RUN: { %kairo %s -DUNHANDLED --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: call_operator.k:72:9: error [SC221E]: unhandled panic: this operator may panic with 'Bad', and 'local' is not marked 'panic'
// CHECK: call_operator.k:76:16: error [SC221E]: unhandled panic: this operator may panic with 'Bad'
// CHECK: call_operator.k:80:16: error [SC221E]: unhandled panic: this operator may panic with 'Bad'
// CHECK: call_operator.k:84:9: error [SC221E]: unhandled panic: this operator may panic with 'Bad'
