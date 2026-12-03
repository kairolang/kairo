// A local moved into an initializer field is destroyed once whatever the
// other fields do to it and whatever order the fields run in.
//
// A field written before the move may store into the local, and a field
// written after it may assign the local again: the fields run in the
// order written, so the first is moved on with what it stored and the
// second builds a new value in a local the move emptied. Where the fields
// of an initializer in a generic body run in declaration order instead,
// the local keeps its destructor, so a store that ran after the move is
// still released.
//
// The same holds for an assignment written in a later operand of a
// `@create` construction or of a call, and its value can be read there.
// The object `@create` builds holds the value the local had where the
// move is written, also when a later operand can leave the function.
//
// An instance of a generic struct or class in a plain function orders its
// fields as any other record does.
//
// `live` counts values that still own something: a leak leaves it above
// zero, a second destruction of a value below.

import std::io::println

var live: i32 = 0

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id; live += 1 }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { if self.id != 0 { live -= 1 } }

    // Releases what it holds, then owns `id`.
    pub fn refill(self, id: i32) -> i32 {
        if self.id != 0 { live -= 1 }
        self.id = id
        live += 1
        return id
    }
}

struct Oops { var code: i32 }

struct B { var a: Res; var n: i32 }
struct Rev { var n: i32; var a: Res }
struct <T> BG { var a: Res; var n: i32; var g: T }
struct <T> RevG { var n: i32; var a: Res; var g: T }
struct WithArr { var n: i32; var xs: [i32; 2]; var a: Res }
struct RB { var a: Res; var n: i32; var x: i32 }

class <T> KG {
    pub var a: Res
    pub var n: i32 = 0
    pub var g: T
}

class W {
    pub var t: Res
    pub var n: i32 = 0
    fn W(self, t: Res, n: i32) { self.t = t; self.n = n }
}

fn mk(k: i32) -> Res { return Res(k) }
fn take(a: Res, n: i32) -> i32 { return a.id * 10 + n }
fn pass(a: Res) -> Res { return a }

fn boom(c: bool) panic(Oops) -> i32 {
    if c { panic Oops { code: 1 } }
    return 7
}

// A store written before the move.
fn anon_store_first() -> i32 {
    var r = Res(1)
    var b: B = { .n: r.refill(2), .a: r }
    return b.n * 10 + b.a.id
}

fn <T> generic_store_first(t: T) -> i32 {
    var r = Res(1)
    var b = BG<T> { n: r.refill(2), a: r, g: t }
    return b.n
}

fn instance_store_first() -> i32 {
    var r = Res(8)
    var b = BG<i32> { n: r.refill(2), a: r, g: 1 }
    return b.n * 10 + b.a.id
}

fn instance_anon_store_first() -> i32 {
    var r = Res(8)
    var b: BG<i32> = { .n: r.refill(2), .a: r, .g: 1 }
    return b.n * 10 + b.a.id
}

fn instance_create_store_first() -> i32 {
    var r  = Res(8)
    var *p = @create KG<i32> { n: r.refill(2), a: r, g: 1 }
    var v  = p->n * 10 + p->a.id
    @destroy p
    return v
}

// A constant array field beside the move.
fn array_field_beside() -> i32 {
    var r = Res(8)
    var w = WithArr { xs: [1, 2], n: r.refill(3), a: r }
    return w.xs[1] * 100 + w.n * 10 + w.a.id
}

// An assignment written after the move.
fn assigned_in_order() -> i32 {
    var r = Res(8)
    var b = B { a: r, n: ({ r = Res(9); (1); }) }
    return b.a.id * 10 + r.id
}

fn assigned_out_of_order() -> i32 {
    var r = Res(8)
    var b = Rev { a: r, n: ({ r = Res(9); (1); }) }
    return b.a.id * 10 + r.id
}

fn assigned_anon() -> i32 {
    var r = Res(8)
    var b: Rev = { .a: r, .n: ({ r = Res(9); (1); }) }
    return b.a.id * 10 + r.id
}

fn instance_assigned() -> i32 {
    var r = Res(8)
    var b = RevG<i32> { a: r, n: ({ r = Res(9); (1); }), g: 1 }
    return b.a.id * 10 + r.id
}

fn <T> assigned_generic(t: T) -> i32 {
    var r = Res(8)
    var b = RevG<T> { a: r, n: ({ r = Res(9); (1); }), g: t }
    return b.n
}

// The local is alive after the initializer: a store into it is released.
fn assigned_then_stored() -> i32 {
    var r = Res(8)
    var b = Rev { a: r, n: ({ r = Res(9); (1); }) }
    return r.refill(3)
}

fn assigned_create(c: bool) panic(Oops) -> i32 {
    var r  = Res(8)
    var *p = @create W(r, ({ r = Res(9); var t = boom(c); (t); }))
    var n  = p->t.id * 10 + r.refill(3)
    @destroy p
    return n
}

fn assigned_create_fields(c: bool) panic(Oops) -> i32 {
    var r  = Res(8)
    var *p = @create Rev { a: r, n: ({ r = Res(9); var t = boom(c); (t); }) }
    var n  = p->a.id * 10 + r.id
    @destroy p
    return n
}

// A read written before the move, the move, then a field that assigns
// the local and can leave.
fn read_moved_assigned_create(c: bool) panic(Oops) -> i32 {
    var r  = Res(8)
    var *p = @create RB { n: r.id, a: r, x: ({ r = Res(9); var t = boom(c); (t); }) }
    var n  = p->n * 100 + p->a.id * 10 + r.id
    @destroy p
    return n
}

// A read written before a call that takes the local, with a later field
// that can leave: the call is computed ahead of the block, and the read
// ahead of the call.
fn read_passed_create(c: bool) panic(Oops) -> i32 {
    var r  = Res(8)
    var *p = @create RB { n: r.id, a: pass(r), x: boom(c) }
    var n  = p->n * 10 + p->a.id
    @destroy p
    return n
}

// The value of the assignment is read where it is written.
fn value_in_order() -> i32 {
    var r = Res(1)
    var b = B { a: r, n: (r = mk(2)).id }
    return b.a.id * 10 + b.n
}

fn value_out_of_order() -> i32 {
    var r = Res(1)
    var b = Rev { a: r, n: (r = mk(2)).id }
    return b.a.id * 10 + b.n
}

fn value_call() -> i32 {
    var r = Res(1)
    return take(r, (r = mk(2)).id)
}

var fails: i32 = 0

// `want` < 0: the value is not pinned.
fn chk(const name: string, got: i32, want: i32) {
    if want >= 0 && got != want {
        println(f"FAIL {name}: {got}, want {want}")
        fails += 1
    }

    if live != 0 {
        println(f"FAIL {name}: live {live}, want 0")
        fails += 1
    }

    live = 0
}

fn main() -> i32 {
    chk("anonymous, store then move", anon_store_first(), 22)
    chk("generic instance, store then move", instance_store_first(), 22)
    chk("generic instance, anonymous, store then move", instance_anon_store_first(), 22)
    chk("generic instance, create, store then move", instance_create_store_first(), 22)
    chk("array field beside the move", array_field_beside(), 233)
    chk("generic, store then move", generic_store_first(1), -1)
    chk("in order, move then assignment", assigned_in_order(), 89)
    chk("out of order, move then assignment", assigned_out_of_order(), 89)
    chk("anonymous, move then assignment", assigned_anon(), 89)
    chk("generic instance, move then assignment", instance_assigned(), 89)
    chk("generic, move then assignment", assigned_generic(1), -1)
    chk("move, assignment, store", assigned_then_stored(), 3)
    var n: i32 = -1
    try { n = assigned_create(false) } catch { }
    chk("create, move then assignment", n, 83)
    try { n = assigned_create(true) } catch { }
    chk("create, move then assignment, leaves", 0, -1)
    try { n = assigned_create_fields(false) } catch { }
    chk("create, fields, move then assignment", n, 89)
    try { n = assigned_create_fields(true) } catch { }
    chk("create, fields, move then assignment, leaves", 0, -1)
    try { n = read_moved_assigned_create(false) } catch { }
    chk("create, fields, read, move, assignment", n, 889)
    try { n = read_moved_assigned_create(true) } catch { }
    chk("create, fields, read, move, assignment, leaves", 0, -1)
    try { n = read_passed_create(false) } catch { }
    chk("create, fields, read then call that takes the local", n, 88)
    try { n = read_passed_create(true) } catch { }
    chk("create, fields, read then call that takes the local, leaves", 0, -1)
    chk("in order, value of the assignment", value_in_order(), 12)
    chk("out of order, value of the assignment", value_out_of_order(), 12)
    chk("call, value of the assignment", value_call(), 12)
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
