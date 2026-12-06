// Run: `return x` of a narrowed nullable of a MOVE type moves the value out
// of the nullable (moves.mdx: returning is a transfer by value; nullables.mdx,
// Narrowing: a known non-null nullable is used as its `T`). A local, a
// by-value parameter narrowed by an early exit, a parameter of a generic
// instance and a builtin `string` each return through one move, and every
// object is destroyed once. `make` moves its `Tracked(id)` into the nullable
// it returns, so a value made by `make` and returned has two moves: that one
// and the return's. `Tracked` counts its constructions, moves and
// destructions; a failure prints the case name, and the exit status is the
// number of failures.

import std::io::println

var failures = 0
var ctors    = 0
var moves    = 0
var dtors    = 0

fn check(const name: string, got: i32, want: i32) {
    if got != want {
        println(f"FAIL {name}: got {got} want {want}")
        failures += 1
    }
}

fn reset() {
    ctors = 0
    moves = 0
    dtors = 0
}

fn balanced(const name: string) {
    check(name, ctors + moves - dtors, 0)
}

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) {
        self.id = id
        ctors += 1
    }

    @move fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = 0
        moves += 1
    }

    fn op finally(self) {
        dtors += 1
    }
}

fn make(id: i32) -> Tracked? {
    if id > 0 {
        return Tracked(id)
    }

    return null
}

fn from_local(id: i32) -> Tracked {
    var f? = make(id)
    if f? {
        return f
    }

    return Tracked(-1)
}

fn from_param(t: Tracked?) -> Tracked {
    if !t? {
        return Tracked(-1)
    }

    return t
}

fn <T> from_generic(x: T?, d: T) -> T {
    if x? {
        return x
    }

    return d
}

fn from_bytes(const b: [const u8;]) -> string {
    var f? = string::from_utf8(b)
    if f? {
        return f
    }

    return string()
}

fn main() -> i32 {
    reset()
    {
        var r = from_local(3)
        check("local", r.id, 3)
        check("local moves", moves, 2)
    }

    balanced("local balanced")

    reset()
    {
        var r = from_local(0)
        check("local null", r.id, -1)
        check("local null moves", moves, 0)
    }

    balanced("local null balanced")

    reset()
    {
        var r = from_param(make(4))
        check("param", r.id, 4)
        check("param moves", moves, 2)
    }

    balanced("param balanced")

    reset()
    {
        var m? = make(5)
        var r  = from_generic(m, Tracked(0))
        check("generic", r.id, 5)
    }

    balanced("generic balanced")

    reset()
    {
        var m? = make(0)
        var r  = from_generic(m, Tracked(6))
        check("generic null", r.id, 6)
    }

    balanced("generic null balanced")

    var s = from_bytes(b"h\xc3\xa9llo")
    if !(s == "héllo") {
        println("FAIL string")
        failures += 1
    }

    return failures
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
