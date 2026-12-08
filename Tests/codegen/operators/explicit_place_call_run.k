// An explicit call of a place operator (`b.op[](i)`, `b.op []=(i)`) is a
// call: its value is the `*T` the operator declares, bound to a variable,
// dereferenced, passed as an argument, and called through a pointer
// receiver. The subscript `b[i]` stays the element itself. Both spellings
// reach one operator, on a type with one `op []`, on a split subscript and
// on a generic class.

import std::io::println

class Buf {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { return &self.a[i] }
}

class One {
    pub var a: [i32; 4] = [5, 6, 7, 8]
    fn op [] (self, i: usize) -> *i32 { return &self.a[i] }
}

class <T> Arr {
    pub var a: [T]
    fn op [] (const self, i: usize) -> *const T { return &self.a[i] }
    fn op []= (self, i: usize) -> *T { return &self.a[i] }
    fn at(const self, i: usize) -> *const T { return self.op[](i) }
}

fn take(p: *const i32) -> i32 { return *p }

fn through(b: *Buf) -> i32 {
    var *w = b->op []=(1)
    *w = 20
    var *r = b->op[](1)
    return *r + take(b->op[](3))
}

fn main() -> i32 {
    var b = Buf()
    var *g = b.op[](2)
    var *s = b.op []=(0)
    *s = 9
    var v  = *b.op[](0)
    var t  = take(b.op[](3))
    var b0 = b[0]
    println(f"{*g} {v} {t} {b0}")

    var o = One()
    var *h = o.op[](1)
    *h = 60
    var o1 = o[1]
    println(f"{o1}")

    var r = Arr<i32>()
    r.a.push(4)
    r.a.push(5)
    var *x = r.op []=(1)
    *x = 50
    var *y = r.op[](1)
    var *z = r.at(0)
    println(f"{*y} {*z}")

    println(f"{through(&b)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 3 9 4 9
// CHECK-NEXT: 60
// CHECK-NEXT: 50 4
// CHECK-NEXT: 24
