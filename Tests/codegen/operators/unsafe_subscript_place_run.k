// `unsafe v[i]` as a place where no write names it: its address where a
// `*const T` is the target and by `const &` runs the unsafe read form, as
// `&v[i]` there runs the safe one. A receiver that settles on a read form
// returning by value, `(unsafe v[i]).get()`, runs the unsafe read form and
// is the value it returns; one whose method takes `self` runs the unsafe
// place form. A builtin array's element and an element reached through an
// unsafe pointer are written and addressed through the prefix.

import std::io::println

class Buf {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { println("get checked"); return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { println("set checked"); return &self.a[i] }
    fn op [] (const self, i: usize) unsafe -> *const i32 { println("get unchecked"); return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { println("set unchecked"); return &self.a[i] }
    fn peek(const self, i: usize) -> *const i32 { return &unsafe self[i] }
}

struct Cell { var n: i32 }

extend Cell {
    fn inc(self) { self.n += 1 }
    fn get(const self) -> i32 { return self.n }
}

class Vals {
    pub var c: [Cell; 2] = [Cell { n: 1 }, Cell { n: 2 }]
    fn op [] (const self, i: usize) -> Cell { println("val get checked"); return self.c[i] }
    fn op []= (self, i: usize) -> *Cell { println("val set checked"); return &self.c[i] }
    fn op [] (const self, i: usize) unsafe -> Cell { println("val get unchecked"); return self.c[i] }
    fn op []= (self, i: usize) unsafe -> *Cell { println("val set unchecked"); return &self.c[i] }
}

fn main() -> i32 {
    var b = Buf()
    var p: *const i32 = &unsafe b[1]
    var *q = const &unsafe b[2]
    var *r = b.peek(3)
    var p2: *const i32 = &b[1]
    println(f"{*p} {*q} {*r} {*p2}")

    var vs = Vals()
    var n = (unsafe vs[1]).get()
    (unsafe vs[1]).inc()
    var m = vs[1].get()
    println(f"{n} {m}")

    var raw: [i32; 3] = [1, 2, 3]
    unsafe raw[1] = 7
    unsafe raw[1] += 1
    var *u = &unsafe raw[2]
    var pp: unsafe *i32 = unsafe &raw[0]
    unsafe pp[0] = 9
    var w = unsafe *(&unsafe pp[1])
    println(f"{raw[0]} {raw[1]} {*u} {w}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: get unchecked
// CHECK-NEXT: get unchecked
// CHECK-NEXT: get unchecked
// CHECK-NEXT: get checked
// CHECK-NEXT: 2 3 4 2
// CHECK-NEXT: val get unchecked
// CHECK-NEXT: val set unchecked
// CHECK-NEXT: val get checked
// CHECK-NEXT: 2 3
// CHECK-NEXT: 9 8 3 8
