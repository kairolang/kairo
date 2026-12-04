// `@create T(args)` builds T in its block from the arguments: no value of
// T is made first and moved there, so a type that cannot be destroyed (a
// deleted or private destructor, Kairo's or C++'s) can be created and held
// through the pointer, the only way such a type may be held. A counting
// move constructor shows every form builds once and moves nothing.

ffi "c++" import "create_undestroyable.h"

import std::io::println
import std::mem::Global

static moves: i32 = 0
static fails: i32 = 0

class Pin {
    pub var n: i32 = 0
    fn Pin(self, n: i32) { self.n = n }
    fn op finally(self) = delete
}

struct Plain {
    pub var n: i32
    fn op finally(self) = delete
}

class Counted {
    pub var n: i32 = 0
    fn Counted(self, n: i32) { self.n = n }
    fn Counted(self) { self.n = 9 }
    @move fn Counted(self, other: Self) {
        self.n = other.n
        moves += 1
    }
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        fails += 1
    }
}

fn main() -> i32 {
    var *p = @create Pin(1)
    check(p->n == 1, "@create Pin(1)")

    var *s = @create Plain { n: 2 }
    check(s->n == 2, "@create Plain { n: 2 }")

    var *d = @create DelDtorArg(3)
    check(d->x == 3, "@create DelDtorArg(3)")

    var *v = @create PrivDtorArg(4)
    check(v->x == 4, "@create PrivDtorArg(4)")

    var *a = @create Counted(5)
    var *b = @create Counted()
    var *c = @create(in: Global) Counted(6)
    check(a->n + b->n + c->n == 20, "the Counted values arrive")
    check(moves == 0, f"@create Counted: {moves} moves")
    @destroy a
    @destroy b
    @destroy(in: Global) c

    // Pin, Plain, DelDtorArg and PrivDtorArg cannot be destroyed, so they
    // are never freed; the process ends here.
    println(f"done, {fails} failures")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: done, 0 failures
