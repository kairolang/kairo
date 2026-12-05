// A `T?` whose payload cannot be copied moves as its `T` does: initializing
// a variable from it, passing it by value (to a generic `T?` parameter too),
// assigning it, capturing it by value and returning it each move the payload
// out (moves.mdx, Copy or move: the type decides). `Tracked` counts its
// constructions, moves and destructions; every case ends with
// constructed + moved == destroyed. A failure prints the case name; the exit
// status is the number of failures.

import std::io::println

var failures = 0
var ctors = 0
var moves = 0
var dtors = 0

fn check(const name: string, got: i32, want: i32) {
    if got != want {
        println(f"FAIL {name}: got {got} want {want}")
        failures += 1
    }
}

fn reset() { ctors = 0; moves = 0; dtors = 0 }
fn balanced(const name: string) { check(name, ctors + moves - dtors, 0) }

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id; ctors += 1 }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0; moves += 1 }
    fn op finally(self) { dtors += 1 }
}

fn take(t: Tracked?) -> i32 {
    if t? { return t.id }
    return -1
}

fn give(t: Tracked?) -> Tracked? { return t }

fn <T> present(a: T?) -> i32 { return if a? => 1 else => 0 }

fn text(s: string?) -> usize {
    var t: string? = s
    return (t ?? "").size()
}

fn main() -> i32 {
    reset()
    {
        var r: Tracked? = Tracked(1)
        var a: Tracked? = r
        check("init", take(a), 1)
    }
    balanced("init balanced")

    reset()
    {
        var s: Tracked? = Tracked(2)
        check("pass", take(s), 2)
    }
    balanced("pass balanced")

    reset()
    {
        var a: Tracked? = Tracked(3)
        var b: Tracked? = null
        b = a
        check("assign", take(b), 3)
    }
    balanced("assign balanced")

    reset()
    {
        var r: Tracked? = Tracked(4)
        var f = fn () |r| -> i32 { return r?.id ?? -1 }
        check("capture", f(), 4)
    }
    balanced("capture balanced")

    reset()
    {
        var g? = give(Tracked(5))
        check("return", take(g), 5)
    }
    balanced("return balanced")

    reset()
    {
        var n: Tracked? = null
        var m: Tracked? = n
        check("null", take(m), -1)
    }
    balanced("null balanced")

    reset()
    {
        var x: Tracked? = Tracked(6)
        check("generic", present(x), 1)
    }
    balanced("generic balanced")

    check("string", text("abc") as i32, 3)
    check("string null", text(null) as i32, 0)

    if failures != 0 { println(f"{failures} failed") }
    return failures
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not='error ['

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
