// `@create T(args)` builds `T(args)` in the block it allocates, so an
// `@inout` constructor parameter binds the caller's object, as in a direct
// `T(args)`: the constructor reads and writes the caller's Box, for a COPY
// Box and a MOVE one alike, and the caller's Box stays usable. Every form
// binds it: `@create`, `@create(in: A)` and `@try_create`. A refused
// `@try_create` runs no constructor, so the caller's Box is untouched.

import std::io::println
import std::mem::Global

static fails: i32 = 0

class Failing {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return &null }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return &null }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return &null }
}

// COPY.
class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
}

// MOVE.
class MBox {
    pub var v: i32
    fn MBox(self, v: i32) { self.v = v }
    @move fn MBox(self, other: Self) { self.v = other.v; other.v = 0 }
}

class Holder {
    pub var seen: i32
    fn Holder(self, @inout b: Box) { self.seen = b.v; b.v = 99 }
}

class MHolder {
    pub var seen: i32
    fn MHolder(self, @inout b: MBox) { self.seen = b.v; b.v = 77 }
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        fails += 1
    }
}

fn copy_box() {
    var b = Box(5)
    var *h = @create Holder(&b)
    check(h->seen == 5 && b.v == 99, f"@create: {h->seen} {b.v}")
    @destroy h

    b.v = 6
    var *g = @create(in: Global) Holder(&b)
    check(g->seen == 6 && b.v == 99, f"@create(in: Global): {g->seen} {b.v}")
    @destroy(in: Global) g

    b.v = 7
    var *t = try @try_create Holder(&b) catch e: AllocError => @create Holder(&b)
    check(t->seen == 7 && b.v == 99, f"@try_create: {t->seen} {b.v}")
    @destroy t

    b.v = 8
    var refused = false
    try {
        var *f = @try_create(in: Failing) Holder(&b)
        check(false, "@try_create(in: Failing) returned")
    } catch e: AllocError {
        refused = true
    }

    check(refused && b.v == 8, f"a refused @try_create leaves the argument alone: {b.v}")
}

fn move_box() {
    var m = MBox(4)
    var *h = @create MHolder(&m)
    check(h->seen == 4 && m.v == 77, f"@create, MOVE: {h->seen} {m.v}")
    @destroy h

    // `m` was not moved: it is read and passed again.
    m.v = 3
    var *k = @create MHolder(&m)
    check(k->seen == 3 && m.v == 77, f"@create again, MOVE: {k->seen} {m.v}")
    @destroy k
}

fn main() -> i32 {
    copy_box()
    move_box()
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
