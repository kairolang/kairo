// An initializer's fields run in the order written (operators.mdx,
// Evaluation Order), whatever order the record or the variant declares
// its fields in, and whether the initializer names its type or takes it
// from where it is used. A field that reads a local, written before the
// field that moves it, reads the value and not what the move left
// behind: by name, through a pointer to the local, or as state the move's
// constructor changes. A field written after the move that assigns the
// local again meets it moved-from, so the field holds the first value and
// the local the second. Two moves with no read between them need no
// order of their own, and each value is still destroyed once.
//
// A field that reads state, written after the move, reads what the move's
// constructor left there. An instance of a generic struct orders its
// fields as a plain struct does. An array field is built in place from
// its literal: a constant one stays where it is, and one that reads or
// runs something has its elements read in their turn.

import std::io::println

var finals: i32 = 0

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { finals += 1 }
}

struct B { var a: Res; var n: i32 }
struct P { var a: Res; var b: Res }
struct K { var a: Res; var n: i32; var m: i32 }
enum Held { Empty, Owned { a: Res, n: i32 } }
struct Rev { var n: i32; var a: Res }

var moves: i32 = 0

class Cnt {
    pub var id: i32 = 0
    fn Cnt(self) { }
    fn Cnt(self, id: i32) { self.id = id }
    @move fn Cnt(self, other: Self) { self.id = other.id; moves += 1 }
}

struct S { var a: Cnt; var n: i32 }
struct S3 { var n: i32; var a: Cnt; var m: i32 }
struct <T> BG { var a: Res; var n: i32; var g: T }
struct <T> NG { var n: i32; var m: i32; var g: T }
struct WithArr { var n: i32; var xs: [i32; 2]; var a: Res }

var gv:  i32 = 4
var seq: i32 = 0

// Each call appends its digit to `seq` and returns what `seq` then is.
fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return seq
}

fn mk(k: i32) -> Res { return Res(k) }

fn record_read_first() -> i32 {
    var r = Res(1)
    var b = B { n: r.id, a: r }
    return b.n * 10 + b.a.id
}

fn record_two_reads() -> i32 {
    var r = Res(3)
    var k = K { m: r.id + 1, n: r.id, a: r }
    return k.m * 100 + k.n * 10 + k.a.id
}

fn variant_read_first() -> i32 {
    var r = Res(2)
    var h = Held::Owned { n: r.id, a: r }
    match h {
        case .Owned(const a, const n) { return n * 10 + a.id }
        default { return -1 }
    }
}

fn record_two_moves() -> i32 {
    var x = Res(4)
    var y = Res(5)
    var p = P { b: y, a: x }
    return p.a.id * 10 + p.b.id
}

fn anon_read_first() -> i32 {
    var r = Res(1)
    var b: B = { .n: r.id, .a: r }
    return b.n * 10 + b.a.id
}

fn pointer_read_first() -> i32 {
    var r  = Res(6)
    var *p = &r
    var b  = B { n: p->id, a: r }
    return b.n * 10 + b.a.id
}

fn state_read_first() -> i32 {
    var c = Cnt(7)
    moves = 0
    var s = S { n: moves, a: c }
    return s.n * 10 + s.a.id
}

fn assigned_after_move() -> i32 {
    var r = Res(8)
    var b = Rev { a: r, n: ({ r = Res(9); (1); }) }
    return b.a.id * 10 + r.id
}

fn anon_assigned_after_move() -> i32 {
    var r = Res(8)
    var b: Rev = { .a: r, .n: ({ r = Res(9); (1); }) }
    return b.a.id * 10 + r.id
}

// The move's constructor has counted the move where each read runs.
fn state_read_after_move() -> i32 {
    var c = Cnt(7)
    moves = 0
    var s = S3 { a: c, n: moves, m: moves }
    return s.n * 100 + s.m * 10 + s.a.id
}

fn state_read_around_move() -> i32 {
    var c = Cnt(7)
    moves = 0
    var s = S3 { m: moves, a: c, n: moves }
    return s.m * 100 + s.n * 10 + s.a.id
}

fn instance_read_first() -> i32 {
    var r = Res(1)
    var b = BG<i32> { n: r.id, a: r, g: 5 }
    return b.n * 10 + b.a.id
}

fn instance_anon_read_first() -> i32 {
    var r = Res(1)
    var b: BG<i32> = { .n: r.id, .a: r, .g: 5 }
    return b.n * 10 + b.a.id
}

fn instance_effects() -> i32 {
    seq = 0
    var g = NG<i32> { m: step(1), n: step(2), g: 0 }
    return g.m * 100 + g.n
}

fn array_constant() -> i32 {
    var r = Res(8)
    var w = WithArr { xs: [1, 2], a: r, n: 3 }
    return w.xs[0] * 1000 + w.xs[1] * 100 + w.a.id * 10 + w.n
}

fn array_reads_state() -> i32 {
    var r = Res(8)
    var w = WithArr { xs: [gv, 2], a: r, n: 3 }
    return w.xs[0] * 1000 + w.xs[1] * 100 + w.a.id * 10 + w.n
}

fn array_reads_moved() -> i32 {
    var r = Res(8)
    var w = WithArr { xs: [r.id, 2], a: r, n: 3 }
    return w.xs[0] * 1000 + w.xs[1] * 100 + w.a.id * 10 + w.n
}

fn array_effects() -> i32 {
    seq = 0
    var w = WithArr { xs: [step(1), step(2)], a: mk(step(3)), n: step(4) }
    return w.xs[0] * 1000000 + w.xs[1] * 10000 + (w.a.id % 10) * 1000 + w.n % 1000
}

var fails: i32 = 0

// `dtors` < 0: the number of destructor calls is not pinned.
fn chk(const name: string, got: i32, want: i32, dtors: i32) {
    if got != want {
        println(f"FAIL {name}: {got}, want {want}")
        fails += 1
    }

    if dtors >= 0 && finals != dtors {
        println(f"FAIL {name}: {finals} destructor calls, want {dtors}")
        fails += 1
    }

    finals = 0
}

fn main() -> i32 {
    chk("record, read then move", record_read_first(), 11, 1)
    chk("record, two reads then move", record_two_reads(), 433, 1)
    chk("variant, read then move", variant_read_first(), 22, 1)
    chk("record, two moves", record_two_moves(), 45, 2)
    chk("anonymous, read then move", anon_read_first(), 11, 1)
    chk("record, read through a pointer then move", pointer_read_first(), 66, -1)
    chk("record, state read then move", state_read_first(), 7, -1)
    chk("record, move then assignment", assigned_after_move(), 89, -1)
    chk("anonymous, move then assignment", anon_assigned_after_move(), 89, -1)
    chk("record, move then state reads", state_read_after_move(), 117, -1)
    chk("record, state reads around the move", state_read_around_move(), 17, -1)
    chk("generic instance, read then move", instance_read_first(), 11, 1)
    chk("generic instance, anonymous, read then move", instance_anon_read_first(), 11, 1)
    chk("generic instance, two effects", instance_effects(), 112, -1)
    chk("array field, constant", array_constant(), 1283, 1)
    chk("array field, state read", array_reads_state(), 4283, 1)
    chk("array field, read of the moved local", array_reads_moved(), 8283, 1)
    chk("array field, effects", array_effects(), 1123234, -1)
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
