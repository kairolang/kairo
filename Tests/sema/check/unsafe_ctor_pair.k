// A safe and an unsafe constructor with the same parameters are two
// overloads: a bare `Box(1)` builds with the safe one, `unsafe Box(1)`
// with the unsafe one, on every path that constructs a value: a local, a
// field's initializer, a base initializer, a vector element, a generic
// class, a defaulted parameter. `@create Box(4)` builds with the safe one
// too; `@create unsafe Box(4)` and the other allocating forms are in
// unsafe_ctor_create_run.k. Which one ran is printed.

import std::io::println

class Box {
    pub var v: i32 = 0
    pub fn Box(self, x: i32) {
        println(f"safe {x}")
        self.v = x
    }

    pub fn Box(self, x: i32) unsafe {
        println(f"unsafe {x}")
        self.v = x + 100
    }
}

class Holder {
    pub var a: Box = Box(1)
    pub var b: Box = unsafe Box(2)
}

// a base initializer without the prefix reaches the safe one
class Derived derives Box {
    pub fn Derived(self) {
        Box::Box(self, 3)
    }
}

class <T> Gen {
    pub var v: T
    pub fn Gen(self, x: T) {
        println("gen safe")
        self.v = x
    }

    pub fn Gen(self, x: T) unsafe {
        println("gen unsafe")
        self.v = x
    }
}

class Def {
    pub var v: i32 = 0
    pub fn Def(self, x: i32 = 7) {
        println(f"def safe {x}")
        self.v = x
    }

    pub fn Def(self, x: i32 = 8) unsafe {
        println(f"def unsafe {x}")
        self.v = x
    }
}

fn main() -> i32 {
    var a = Box(1)
    var b = unsafe Box(1)
    unsafe {
        var c = unsafe Box(9)
    }

    var *q = @create Box(4)
    @destroy q
    var h        = Holder()
    var d        = Derived()
    var v: [Box] = []
    v.push(unsafe Box(5))
    var g = Gen<i32>(1)
    var u = unsafe Gen<i32>(1)
    var e = Def()
    var f = unsafe Def()
    return a.v + b.v + h.b.v + d.v + v[0].v - 312
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-NOT: {{.}}
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.exe | %FileCheck %s
// CHECK: safe 1
// CHECK-NEXT: unsafe 1
// CHECK-NEXT: unsafe 9
// CHECK-NEXT: safe 4
// CHECK-NEXT: safe 1
// CHECK-NEXT: unsafe 2
// CHECK-NEXT: safe 3
// CHECK-NEXT: unsafe 5
// CHECK-NEXT: gen safe
// CHECK-NEXT: gen unsafe
// CHECK-NEXT: def safe 7
// CHECK-NEXT: def unsafe 8
