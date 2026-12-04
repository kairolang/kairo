// The fields of an initializer of a generic type in a generic body
// (`BG<T> { .. }`) run in the order written, as those of any other
// record do (operators.mdx, Evaluation Order): the order its fields are
// declared in is the generic struct's own. Each value is still destroyed
// once: one written before the move of a local is moved on with what it
// stored, and one written after it that assigns the local again leaves
// the second value in the local.
//
// A field of the type parameter's type, built by a call with an effect,
// is moved into its field: a move-only instance has no copy. A parameter
// of that type read by a field written before the one it is moved into
// is read before the move, at a move-only instance as at a copyable one.
//
// `live` counts values that still own something: a leak leaves it above
// zero, a second destruction of a value below.

import std::io::println

var live: i32 = 0
var seq:  i32 = 0

interface Get {
    fn get(const self) -> i32
}

class Res impl Get {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) {
        self.id = id
        live += 1
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            live -= 1
        }
    }

    pub fn get(const self) -> i32 {
        return self.id
    }

    // Releases what it holds, then owns `id`.
    pub fn refill(self, id: i32) -> i32 {
        if self.id != 0 {
            live -= 1
        }

        self.id = id
        live += 1
        return id
    }
}

class Cp impl Get {
    pub var v: i32 = 0
    fn Cp(self, v: i32) {
        self.v = v
    }

    pub fn get(const self) -> i32 {
        return self.v
    }
}

// Each call appends its digit to `seq` and returns what `seq` then is.
fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return seq
}

fn <T> pass(d: i32, x: T) -> T {
    step(d)
    return x
}

fn mk(k: i32) -> Res {
    return Res(k)
}

struct <T> WG { var g: T; var m: i32 }
struct <T> NG { var g: T; var n: i32; var m: i32 }
struct <T> BG { var a: Res; var n: i32; var g: T }
struct <T> RevG { var n: i32; var a: Res; var g: T }

class <T> KG {
    pub var g: T
    pub var n: i32 = 0
    pub var m: i32 = 0
}

// Three effects written against declaration order.
fn <T> effects(x: T) -> i32 {
    seq = 0
    var b = NG<T> { m: step(1), n: step(2), g: pass(3, x) }
    return b.m * 1000 + b.n
}

fn <T> anon_effects(x: T) -> i32 {
    seq = 0
    var b: NG<T> = { .m: step(1), .n: step(2), .g: pass(3, x) }
    return b.m * 1000 + b.n
}

fn <T> create_effects(x: T) -> i32 {
    seq = 0
    var *p = @create KG<T> { m: step(1), n: step(2), g: pass(3, x) }
    var v  = p->m * 1000 + p->n
    @destroy p
    return v
}

// The value of the type parameter's type is a move-only instance.
fn <T> moved_value(x: T) -> i32 {
    seq = 0
    var b = NG<T> { n: step(1), g: pass(2, x) }
    return b.n
}

// The parameter itself is read, then moved.
fn <T impl Get> read_then_move(x: T) -> i32 {
    var w = WG<T> { m: x.get(), g: x }
    return w.m * 10 + w.g.get()
}

// A store written before the move.
fn <T> store_first(t: T) -> i32 {
    var r = Res(1)
    var b = BG<T> { n: r.refill(2), a: r, g: t }
    return b.n * 10 + b.a.id
}

// An assignment written after the move.
fn <T> assigned(t: T) -> i32 {
    var r = Res(8)
    var b = RevG<T> { a: r, n: ({ r = Res(9); (1); }), g: t }
    return b.a.id * 10 + r.id
}

// The value of the assignment is read where it is written.
fn <T> assigned_value(t: T) -> i32 {
    var r = Res(1)
    var b = RevG<T> { a: r, n: (r = mk(2)).id, g: t }
    return b.a.id * 10 + b.n
}

var fails: i32 = 0

fn chk(const name: string, got: i32, want: i32) {
    if got != want {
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
    chk("effects", effects(5), 1012)
    chk("effects, seq", seq, 123)
    chk("anonymous, effects", anon_effects(5), 1012)
    chk("anonymous, effects, seq", seq, 123)
    chk("create, effects", create_effects(5), 1012)
    chk("create, effects, seq", seq, 123)
    chk("move-only value", moved_value(Res(4)), 1)
    chk("move-only value, seq", seq, 12)
    chk("effects at a move-only instance", effects(Res(4)), 1012)
    chk("read then move, move-only", read_then_move(Res(4)), 44)
    chk("read then move, copyable", read_then_move(Cp(3)), 33)
    chk("store then move", store_first(1), 22)
    chk("move then assignment", assigned(1), 89)
    chk("value of the assignment", assigned_value(1), 12)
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
