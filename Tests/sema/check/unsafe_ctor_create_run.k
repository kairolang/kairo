// `@create unsafe T(args)` builds with T's unsafe constructor and
// `@create T(args)` with the safe one, on every allocating form that takes a
// construction: @create, @try_create, @create(in: A), @try_create(in: A) and
// @cxx::new. A prefix in front of the allocation is the allocation's, and
// the safe one runs (SC469W). Each constructor says which one ran and where
// it built the object: at the address the allocation returns, and the
// move-only argument is moved into the constructor once.

import builtin::base::alloc::*
import std::io::println

static moves: i32   = 0
static at:    usize = 0

class Tok {
    pub var v: i32
    pub fn Tok(self, v: i32) {
        self.v = v
    }

    @move fn Tok(self, other: Self) {
        moves += 1
        self.v = other.v
    }
}

class Box {
    pub var v: i32 = 0
    pub fn Box(self, t: Tok, x: i32) {
        at     = (&self) as usize
        self.v = t.v + x
        println(f"safe {self.v}")
    }

    pub fn Box(self, t: Tok, x: i32) unsafe {
        at     = (&self) as usize
        self.v = t.v + x + 100
        println(f"unsafe {self.v}")
    }
}

class A {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }
}

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn main() -> i32 {
    var t1 = Tok(1)
    var *a = @create unsafe Box(t1, 0)
    check(at == (a as usize) && moves == 1, "@create unsafe")
    @destroy a

    var t2 = Tok(2)
    var *b = @create Box(t2, 0)
    check(at == (b as usize) && moves == 2, "@create")
    @destroy b

    var t3     = Tok(3)
    var c: *Box? = try @try_create unsafe Box(t3, 0) catch err: AllocError => null
    check(c? && at == (c as usize) && moves == 3, "@try_create unsafe")
    if c? {
        @destroy c
    }

    var t4 = Tok(4)
    var *d = @create(in: A) unsafe Box(t4, 0)
    check(at == (d as usize) && moves == 4, "@create(in: A) unsafe")
    @destroy(in: A) d

    var t5     = Tok(5)
    var e: *Box? = try @try_create(in: A) unsafe Box(t5, 0) catch err: AllocError => null
    check(e? && at == (e as usize) && moves == 5, "@try_create(in: A) unsafe")
    if e? {
        @destroy(in: A) e
    }

    var t6          = Tok(6)
    var unsafe *f = @cxx::new unsafe Box(t6, 0)
    check(at == (f as usize) && moves == 6, "@cxx::new unsafe")
    unsafe {
        @cxx::delete f
    }

    var t7 = Tok(7)
    var *g = unsafe @create Box(t7, 0)
    check(at == (g as usize) && moves == 7, "unsafe @create")
    @destroy g

    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: unsafe 101
// CHECK-NEXT: safe 2
// CHECK-NEXT: unsafe 103
// CHECK-NEXT: unsafe 104
// CHECK-NEXT: unsafe 105
// CHECK-NEXT: unsafe 106
// CHECK-NEXT: safe 7
// CHECK-NEXT: ok
