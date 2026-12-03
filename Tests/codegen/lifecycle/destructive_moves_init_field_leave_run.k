// A local moved into an initializer field next to a field that can leave
// the function. Kairo runs the fields in the order written, and a value
// that can leave is computed ahead of the rest in a construction `@create`
// builds, in a variant's payload and in an initializer written out of
// declaration order. On every path the value is destroyed once: not left
// alive where the move never ran, and not destroyed twice where it did.
// `live` counts values that still own something, so a leak leaves it
// above zero and a second destruction of a value below; `finals` counts
// destructor calls where the count is the same whichever way it is built.

import std::io::println

var live: i32   = 0
var finals: i32 = 0

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id; live += 1 }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { finals += 1; if self.id != 0 { live -= 1 } }
}

struct Oops { var code: i32 }

struct B { var a: Res; var n: i32 }
struct Rev { var n: i32; var a: Res }
struct <T> BG { var a: Res; var n: i32; var g: T }
struct <T> RevG { var n: i32; var a: Res; var g: T }
enum Held { Empty, Owned { t: Res } }
struct Outer { var h: Held = Held::Empty; var n: i32 }

class W {
    pub var t: Res
    pub var n: i32 = 0
    fn W(self, t: Res, n: i32) { self.t = t; self.n = n }
}

fn boom(c: bool) panic(Oops) -> i32 {
    if c { panic Oops { code: 1 } }
    return 7
}

// Declaration order: the field is built, then the call leaves and the
// built field is destroyed.
fn in_order(c: bool) panic(Oops) -> i32 {
    var r = Res(1)
    var b = B { a: r, n: boom(c) }
    return b.n
}

// `n` is declared first, so its value is computed before `a` is built:
// when the call leaves, `r` was never moved.
fn out_of_order(c: bool) panic(Oops) -> i32 {
    var r = Res(2)
    var b = Rev { a: r, n: boom(c) }
    return b.n
}

// An instance of a generic struct, as a plain one.
fn instance_in_order(c: bool) panic(Oops) -> i32 {
    var r = Res(6)
    var b = BG<i32> { a: r, n: boom(c), g: 1 }
    return b.n
}

fn instance_out_of_order(c: bool) panic(Oops) -> i32 {
    var r = Res(7)
    var b = RevG<i32> { a: r, n: boom(c), g: 1 }
    return b.n
}

fn anon_in_order(c: bool) panic(Oops) -> i32 {
    var r = Res(3)
    var b: B = { .a: r, .n: boom(c) }
    return b.n
}

fn anon_plain() -> i32 {
    var r = Res(4)
    var b: B = { .a: r, .n: 3 }
    return b.n
}

// The call is computed before the block is allocated and before the
// variant is built.
fn create_nested(c: bool) panic(Oops) -> i32 {
    var r = Res(5)
    var *p = @create Outer { h: Held::Owned { t: r }, n: boom(c) }
    var n = p->n
    @destroy p
    return n
}

fn create_direct(c: bool) panic(Oops) -> i32 {
    var r = Res(6)
    var *p = @create B { a: r, n: boom(c) }
    var n = p->n
    @destroy p
    return n
}

fn create_ctor(c: bool) panic(Oops) -> i32 {
    var r = Res(7)
    var *p = @create W(r, boom(c))
    var n = p->n
    @destroy p
    return n
}

// The catch arm is reached with `r` moved (declaration order) or never
// moved (the other order); the assignment there builds over neither a
// live value nor a missing one.
fn catch_in_order(c: bool) {
    var r = Res(8)
    try {
        var b = B { a: r, n: boom(c) }
    } catch {
        r = Res(9)
    }
}

fn catch_out_of_order(c: bool) {
    var r = Res(10)
    try {
        var b = Rev { a: r, n: boom(c) }
    } catch {
        r = Res(11)
    }
}

var fails: i32 = 0

// `want` < 0: the number of destructor calls is not pinned.
fn chk(const name: string, want: i32) {
    if live != 0 {
        println(f"FAIL {name}: live {live}, want 0")
        fails += 1
    }

    if want >= 0 && finals != want {
        println(f"FAIL {name}: {finals} destructor calls, want {want}")
        fails += 1
    }

    live   = 0
    finals = 0
}

fn main() -> i32 {
    try { in_order(false) } catch { }
    chk("in order", 1)
    try { in_order(true) } catch { }
    chk("in order, leaves", 1)
    try { out_of_order(false) } catch { }
    chk("out of order", 1)
    try { out_of_order(true) } catch { }
    chk("out of order, leaves", 1)
    try { instance_in_order(false) } catch { }
    chk("generic instance, in order", 1)
    try { instance_in_order(true) } catch { }
    chk("generic instance, in order, leaves", 1)
    try { instance_out_of_order(false) } catch { }
    chk("generic instance, out of order", 1)
    try { instance_out_of_order(true) } catch { }
    chk("generic instance, out of order, leaves", 1)
    try { anon_in_order(false) } catch { }
    chk("anonymous", -1)
    try { anon_in_order(true) } catch { }
    chk("anonymous, leaves", -1)
    anon_plain()
    chk("anonymous, nothing leaves", 1)
    try { create_nested(false) } catch { }
    chk("create, variant field", 1)
    try { create_nested(true) } catch { }
    chk("create, variant field, leaves", 1)
    try { create_direct(false) } catch { }
    chk("create, field", 1)
    try { create_direct(true) } catch { }
    chk("create, field, leaves", 1)
    try { create_ctor(false) } catch { }
    chk("create, constructor argument", -1)
    try { create_ctor(true) } catch { }
    chk("create, constructor argument, leaves", 1)
    catch_in_order(false)
    chk("catch, in order", 1)
    catch_in_order(true)
    chk("catch, in order, leaves", -1)
    catch_out_of_order(false)
    chk("catch, out of order", 1)
    catch_out_of_order(true)
    chk("catch, out of order, leaves", -1)
    println(f"fails {fails}")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
// OUT-NOT: FAIL
// OUT: fails 0
