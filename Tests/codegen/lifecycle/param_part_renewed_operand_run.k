// A by-value parameter whose class holds a part with a destructor: the function
// gives the part a new value, by assignment, through a method, a pointer or a
// closure. The value the call passed ends then, also where the operand was
// bound to a local ahead of the call because a later operand is a call. It
// does not matter whether the class writes its own '@move' or how deep in it
// the part lies.

import std::io::println

var made:  [i32; 16] = [0; 16]
var ended: [i32; 16] = [0; 16]
var last:  i32       = 0

fn mk() -> i32 {
    last += 1
    made[last] += 1
    return last
}

/// An object 0 is none.
fn end(id: i32) {
    if id > 0 {
        ended[id] += 1
    }
}

@no_inline fn two() -> i32 {
    return 2
}

/// Each object made since the last row that did not end once.
fn row(const name: string) {
    var s: string = ""
    for var i: i32 = 1; i <= last; ++i {
        if ended[i] != made[i] {
            s += f" object {i} ended {ended[i]} times"
        }

        made[i]  = 0
        ended[i] = 0
    }

    last = 0
    if s.size() == 0 {
        s = " ok"
    }

    println(f"{name}:{s}")
}

/// Its move is memberwise and leaves the number too, so only its destructor
/// tells what it holds.
class Part {
    pub var id: i32

    fn Part(self, id: i32) {
        self.id = id
    }

    @move fn Part(self, other: Self) = default

    fn op finally(self) {
        end(self.id)
    }

    fn renew(self) {
        var y = Part(mk())
        self = y
    }
}

fn renew(@inout x: Part) {
    x.renew()
}

class Written {
    pub var part: Part

    fn Written(self) {
        self.part = Part(mk())
    }

    @move fn Written(self, other: Self) {
        self.part = other.part
    }
}

class Default {
    pub var part: Part

    fn Default(self) {
        self.part = Part(mk())
    }

    @move fn Default(self, other: Self) = default
}

class Deep {
    pub var part: Written = Written()

    fn Deep(self) { }

    @move fn Deep(self, other: Self) {
        self.part = other.part
    }
}

class DeepDefault {
    pub var part: Written = Written()

    fn DeepDefault(self) { }

    @move fn DeepDefault(self, other: Self) = default
}

class <T> Pair {
    pub var part: Part
    pub var tag:  T

    fn Pair(self, tag: T) {
        self.part = Part(mk())
        self.tag  = tag
    }

    @move fn Pair(self, other: Self) {
        self.part = other.part
        self.tag  = other.tag
    }
}

class Taker {
    fn Taker(self) { }

    fn take_written(self, x: Written, n: i32) {
        x.part.renew()
    }

    fn take_default(self, x: Default, n: i32) {
        x.part.renew()
    }

    fn take_deep(self, x: Deep, n: i32) {
        x.part.part.renew()
    }

    fn take_deepdefault(self, x: DeepDefault, n: i32) {
        x.part.part.renew()
    }
}

fn assign_written(x: Written, n: i32) {
    var y = Part(mk())
    x.part = y
}

fn method_written(x: Written, n: i32) {
    x.part.renew()
}

fn lent_written(x: Written, n: i32) {
    renew(&x.part)
}

fn pointer_written(x: Written, n: i32) {
    var *p = &x
    p->part.renew()
}

fn closure_written(x: Written, n: i32) {
    var f = fn ()|*| {
        x->part.renew()
    }

    f()
}

fn rows_written() {
    assign_written(Written(), two())
    row("written, assigned")
    method_written(Written(), two())
    row("written, by a method")
    lent_written(Written(), two())
    row("written, by reference")
    pointer_written(Written(), two())
    row("written, by a pointer")
    closure_written(Written(), two())
    row("written, by a closure")
    var t = Taker()
    t.take_written(Written(), two())
    row("written, in a method")
    var f: fn (Written, i32) -> void = assign_written
    f(Written(), two())
    row("written, through a value")
}

fn assign_default(x: Default, n: i32) {
    var y = Part(mk())
    x.part = y
}

fn method_default(x: Default, n: i32) {
    x.part.renew()
}

fn lent_default(x: Default, n: i32) {
    renew(&x.part)
}

fn pointer_default(x: Default, n: i32) {
    var *p = &x
    p->part.renew()
}

fn closure_default(x: Default, n: i32) {
    var f = fn ()|*| {
        x->part.renew()
    }

    f()
}

fn rows_default() {
    assign_default(Default(), two())
    row("default, assigned")
    method_default(Default(), two())
    row("default, by a method")
    lent_default(Default(), two())
    row("default, by reference")
    pointer_default(Default(), two())
    row("default, by a pointer")
    closure_default(Default(), two())
    row("default, by a closure")
    var t = Taker()
    t.take_default(Default(), two())
    row("default, in a method")
    var f: fn (Default, i32) -> void = assign_default
    f(Default(), two())
    row("default, through a value")
}

fn assign_deep(x: Deep, n: i32) {
    var y = Part(mk())
    x.part.part = y
}

fn method_deep(x: Deep, n: i32) {
    x.part.part.renew()
}

fn lent_deep(x: Deep, n: i32) {
    renew(&x.part.part)
}

fn pointer_deep(x: Deep, n: i32) {
    var *p = &x
    p->part.part.renew()
}

fn closure_deep(x: Deep, n: i32) {
    var f = fn ()|*| {
        x->part.part.renew()
    }

    f()
}

fn rows_deep() {
    assign_deep(Deep(), two())
    row("deep, assigned")
    method_deep(Deep(), two())
    row("deep, by a method")
    lent_deep(Deep(), two())
    row("deep, by reference")
    pointer_deep(Deep(), two())
    row("deep, by a pointer")
    closure_deep(Deep(), two())
    row("deep, by a closure")
    var t = Taker()
    t.take_deep(Deep(), two())
    row("deep, in a method")
    var f: fn (Deep, i32) -> void = assign_deep
    f(Deep(), two())
    row("deep, through a value")
}

fn assign_deepdefault(x: DeepDefault, n: i32) {
    var y = Part(mk())
    x.part.part = y
}

fn method_deepdefault(x: DeepDefault, n: i32) {
    x.part.part.renew()
}

fn lent_deepdefault(x: DeepDefault, n: i32) {
    renew(&x.part.part)
}

fn pointer_deepdefault(x: DeepDefault, n: i32) {
    var *p = &x
    p->part.part.renew()
}

fn closure_deepdefault(x: DeepDefault, n: i32) {
    var f = fn ()|*| {
        x->part.part.renew()
    }

    f()
}

fn rows_deepdefault() {
    assign_deepdefault(DeepDefault(), two())
    row("deepdefault, assigned")
    method_deepdefault(DeepDefault(), two())
    row("deepdefault, by a method")
    lent_deepdefault(DeepDefault(), two())
    row("deepdefault, by reference")
    pointer_deepdefault(DeepDefault(), two())
    row("deepdefault, by a pointer")
    closure_deepdefault(DeepDefault(), two())
    row("deepdefault, by a closure")
    var t = Taker()
    t.take_deepdefault(DeepDefault(), two())
    row("deepdefault, in a method")
    var f: fn (DeepDefault, i32) -> void = assign_deepdefault
    f(DeepDefault(), two())
    row("deepdefault, through a value")
}

fn <T> generic(x: Pair<T>, n: i32) {
    x.part.renew()
}

fn <T> calls_generic(t: T) {
    generic(Pair<T>(t), two())
}

fn main() -> i32 {
    rows_written()
    rows_default()
    rows_deep()
    rows_deepdefault()
    generic(Pair<i32>(1), two())
    row("generic")
    calls_generic(1)
    row("generic caller")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: written, assigned: ok
// CHECK: written, by a method: ok
// CHECK: written, by reference: ok
// CHECK: written, by a pointer: ok
// CHECK: written, by a closure: ok
// CHECK: written, in a method: ok
// CHECK: written, through a value: ok
// CHECK: default, assigned: ok
// CHECK: default, by a method: ok
// CHECK: default, by reference: ok
// CHECK: default, by a pointer: ok
// CHECK: default, by a closure: ok
// CHECK: default, in a method: ok
// CHECK: default, through a value: ok
// CHECK: deep, assigned: ok
// CHECK: deep, by a method: ok
// CHECK: deep, by reference: ok
// CHECK: deep, by a pointer: ok
// CHECK: deep, by a closure: ok
// CHECK: deep, in a method: ok
// CHECK: deep, through a value: ok
// CHECK: deepdefault, assigned: ok
// CHECK: deepdefault, by a method: ok
// CHECK: deepdefault, by reference: ok
// CHECK: deepdefault, by a pointer: ok
// CHECK: deepdefault, by a closure: ok
// CHECK: deepdefault, in a method: ok
// CHECK: deepdefault, through a value: ok
// CHECK: generic: ok
// CHECK: generic caller: ok
