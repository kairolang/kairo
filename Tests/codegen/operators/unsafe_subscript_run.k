// A safe and an unsafe subscript side by side, each form printing which
// one ran. `unsafe v[i]` runs the unsafe `op []`, `unsafe v[i] = x` and
// `unsafe v[i] += x` the unsafe `op []=` (the place form or the setter),
// and a bare subscript the safe one, inside an unsafe block too. Covered:
// a split subscript (`op []` + `op []=`), a type with one `op []`, the
// setter form, a generic class, a subscript reached through a pointer, a
// member written through `(unsafe v[i]).f`, a method receiver, `&unsafe
// v[i]`, and the explicit spellings `unsafe v.op[](i)` / `unsafe v.op
// []=(i)`.

import std::io::println

class Buf {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { println("get checked"); return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { println("set checked"); return &self.a[i] }
    fn op [] (const self, i: usize) unsafe -> *const i32 { println("get unchecked"); return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { println("set unchecked"); return &self.a[i] }
}

class One {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (self, i: usize) -> *i32 { println("one checked"); return &self.a[i] }
    fn op [] (self, i: usize) unsafe -> *i32 { println("one unchecked"); return &self.a[i] }
}

class Kv {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> i32 { println("kv get checked"); return self.a[i] }
    fn op []= (self, i: usize, v: i32) { println("kv put checked"); self.a[i] = v }
    fn op [] (const self, i: usize) unsafe -> i32 { println("kv get unchecked"); return self.a[i] }
    fn op []= (self, i: usize, v: i32) unsafe { println("kv put unchecked"); self.a[i] = v }
}

class <T> Arr {
    pub var a: [T]
    fn op [] (const self, i: usize) -> *const T { println("arr get checked"); return &self.a[i] }
    fn op []= (self, i: usize) -> *T { println("arr set checked"); return &self.a[i] }
    fn op [] (const self, i: usize) unsafe -> *const T { println("arr get unchecked"); return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *T { println("arr set unchecked"); return &self.a[i] }
    fn peek(const self, i: usize) -> *const T { return &unsafe self[i] }
}

struct Cell { var n: i32 }

extend Cell {
    fn inc(self) { self.n += 1 }
    fn get(const self) -> i32 { return self.n }
}

class Cells {
    pub var c: [Cell; 2] = [Cell { n: 1 }, Cell { n: 2 }]
    fn op [] (const self, i: usize) -> *const Cell { println("cell get checked"); return &self.c[i] }
    fn op []= (self, i: usize) -> *Cell { println("cell set checked"); return &self.c[i] }
    fn op [] (const self, i: usize) unsafe -> *const Cell { println("cell get unchecked"); return &self.c[i] }
    fn op []= (self, i: usize) unsafe -> *Cell { println("cell set unchecked"); return &self.c[i] }
}

fn take(p: *const i32) -> i32 { return *p }

fn through(b: *Buf) -> i32 {
    unsafe (*b)[1] = 20
    var *p = unsafe b->op[](1)
    var *q = unsafe b->op []=(2)
    *q = 21
    return *p + (*b)[2]
}

fn main() -> i32 {
    var b = Buf()
    var x = unsafe b[1]
    unsafe b[2] = 9
    unsafe b[2] += 1
    var *e = &unsafe b[3]
    var x2 = b[1]
    b[2] += 1
    unsafe { var u = b[0] }
    println(f"{x} {x2} {b.a[2]} {*e}")

    var *g = unsafe b.op[](0)
    var *h = unsafe b.op []=(0)
    *h = 40
    var *g2 = b.op[](0)
    var t   = take(unsafe b.op[](3))
    println(f"{*g} {*g2} {t}")

    println(f"{through(&b)}")

    var o = One()
    var y = unsafe o[0]
    unsafe o[0] = 5
    unsafe o[0] += 1
    var y2 = o[0]
    println(f"{y} {y2}")

    var k = Kv()
    unsafe k[1] = 8
    var z = unsafe k[1]
    k[2] = 9
    unsafe k.op []=(3, 7)
    var z2 = unsafe k.op[](3)
    println(f"{z} {z2} {k.a[2]}")

    var r = Arr<i32>()
    r.a.push(4)
    r.a.push(5)
    var g3 = unsafe r[0]
    unsafe r[1] = 7
    var *pk = r.peek(1)
    var g4 = r[0]
    println(f"{g3} {*pk} {g4}")

    var cs = Cells()
    (unsafe cs[0]).n = 10
    var n1 = (unsafe cs[1]).n
    (unsafe cs[1]).inc()
    var n2 = (unsafe cs[1]).get()
    println(f"{cs.c[0].n} {n1} {n2}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: get unchecked
// CHECK-NEXT: set unchecked
// CHECK-NEXT: set unchecked
// CHECK-NEXT: set unchecked
// CHECK-NEXT: get checked
// CHECK-NEXT: set checked
// CHECK-NEXT: get checked
// CHECK-NEXT: 2 2 11 4
// CHECK-NEXT: get unchecked
// CHECK-NEXT: set unchecked
// CHECK-NEXT: get checked
// CHECK-NEXT: get unchecked
// CHECK-NEXT: 40 40 4
// CHECK-NEXT: set unchecked
// CHECK-NEXT: get unchecked
// CHECK-NEXT: set unchecked
// CHECK-NEXT: get checked
// CHECK-NEXT: 41
// CHECK-NEXT: one unchecked
// CHECK-NEXT: one unchecked
// CHECK-NEXT: one unchecked
// CHECK-NEXT: one checked
// CHECK-NEXT: 1 6
// CHECK-NEXT: kv put unchecked
// CHECK-NEXT: kv get unchecked
// CHECK-NEXT: kv put checked
// CHECK-NEXT: kv put unchecked
// CHECK-NEXT: kv get unchecked
// CHECK-NEXT: 8 7 9
// CHECK-NEXT: arr get unchecked
// CHECK-NEXT: arr set unchecked
// CHECK-NEXT: arr get unchecked
// CHECK-NEXT: arr get checked
// CHECK-NEXT: 4 7 4
// CHECK-NEXT: cell set unchecked
// CHECK-NEXT: cell get unchecked
// CHECK-NEXT: cell set unchecked
// CHECK-NEXT: cell get unchecked
// CHECK-NEXT: 10 2 3
