// `@create T(args)` hands a move-only argument to T's constructor once, as a
// direct `T(args)` does: the constructor consumes it, and neither the
// caller's local nor a temporary is destroyed again after the move. So a
// counting `op finally` runs once per M, when the object holding it is
// destroyed, whichever form built it.

import std::io::println
import std::mem::Global

static dropped: i32 = 0
static fails: i32 = 0

// MOVE, with a counting destructor.
class M {
    pub var v: i32
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) = default
    fn op finally(self) { dropped += 1 }
}

class W {
    pub var m: M
    fn W(self, m: M) { self.m = m }
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        fails += 1
    }
}

fn from_local() {
    dropped = 0
    {
        var m = M(1)
        var *w = @create W(m)
        check(w->m.v == 1, "the local's value arrives")
        @destroy w
    }

    check(dropped == 1, f"@create W(m): {dropped} destructor runs")
}

fn from_temporary() {
    dropped = 0
    {
        var *w = @create W(M(2))
        @destroy w
    }

    check(dropped == 1, f"@create W(M(2)): {dropped} destructor runs")

    dropped = 0
    {
        var *w = @create(in: Global) W(M(3))
        @destroy(in: Global) w
    }

    check(dropped == 1, f"@create(in: Global) W(M(3)): {dropped} destructor runs")

    dropped = 0
    {
        var *w = try @try_create W(M(4)) catch e: AllocError => @create W(M(0))
        @destroy w
    }

    check(dropped == 1, f"@try_create W(M(4)): {dropped} destructor runs")
}

fn direct() {
    dropped = 0
    {
        var *p = @create M(5)
        @destroy p
    }

    check(dropped == 1, f"@create M(5): {dropped} destructor runs")
}

fn main() -> i32 {
    from_local()
    from_temporary()
    direct()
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
