// A record temporary passed to a `const` parameter lives to the end of its
// full-expression, also when a later argument has an effect and the
// temporary is bound ahead of it to keep the order written. A callee that
// returns a pointer into the temporary is read through in the same
// statement: by `*`, by `->`, as another call's argument, in an f-string
// hole, a condition or an operator. The destructor poisons the value, so a
// read after it prints -1. A pointer the callee returns that points
// elsewhere is still a place: a write through it reaches the object.

import std::io::println

var counter: i32 = 0
var g: i32 = 100

struct In {
    var v: i32 = 0
}

class R {
    var id: In
    fn R(self, id: i32) { self.id.v = id }
    @copy fn R(self, const other: Self) { self.id.v = other.id.v }
    fn op finally(self) { self.id.v = -1 }
    fn idp(const self, k: i32) -> *const i32 { return &self.id.v }
}

fn make(id: i32) -> R { return R(id) }
fn side() -> i32 { counter += 1; return counter }
fn first(const r: R, k: i32) -> *const i32 { return &r.id.v }
fn inner(const r: R, k: i32) -> *const In { return &r.id }
fn pick(const r: R, k: i32, p: *i32) -> *i32 { return p }
fn use(p: *const i32) -> i32 { return *p }
fn use2(a: i32, p: *const i32) -> i32 { return *p }

fn main() -> i32 {
    println(f"hole={*first(make(1), side())}")
    var a = *first(make(2), side())
    println(f"local={a}")
    var b = inner(make(3), side())->v
    println(f"arrow={b}")
    var c = use(first(make(4), side()))
    println(f"arg={c}")
    var d = use2(side(), first(make(5), side()))
    println(f"arg2={d}")
    var e = *make(6).idp(side())
    println(f"recv={e}")
    if *first(make(7), side()) == 7 {
        println("cond=7")
    } else {
        println("cond=bad")
    }

    var f = *first(make(8), side()) * 10 + side()
    println(f"binop={f - counter}")
    *pick(make(9), side(), &g) = 5
    println(f"store={g}")
    ++*pick(make(10), side(), &g)
    println(f"inc={g}")
    println(f"sides={counter}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d %t.o2.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: hole=1
// CHECK-NEXT: local=2
// CHECK-NEXT: arrow=3
// CHECK-NEXT: arg=4
// CHECK-NEXT: arg2=5
// CHECK-NEXT: recv=6
// CHECK-NEXT: cond=7
// CHECK-NEXT: binop=80
// CHECK-NEXT: store=5
// CHECK-NEXT: inc=6
// CHECK-NEXT: sides=12
