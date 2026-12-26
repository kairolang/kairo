// A nullable value with no name is a right argument in a generic body where
// the parameter takes it: the overload on the nullable beside one on the value,
// a parameter declared nullable, and a type parameter deduced as the nullable.

import std::io::println

class <T> Bag {
    pub var n: i32 = 0
    fn Bag(self) { }

    fn has(self, x: T?) -> bool {
        return x?
    }
}

fn <T> pick(x: T) -> i32 {
    return 1
}

fn <T> pick(x: T?) -> i32 {
    return 2
}

fn <T> pick_pointer(x: *T) -> i32 {
    return 1
}

fn <T> pick_pointer(x: *T?) -> i32 {
    return 2
}

fn <T> has(x: T?) -> bool {
    return x?
}

fn <U> same(x: U) -> U {
    return x
}

fn <T> overloaded(@inout xs: [T], @inout ps: [*T]) {
    println(f"{pick(xs.pop())} {pick<T>(xs.pop())} {pick_pointer(ps.pop())}")
}

fn <T> declared(@inout xs: [T], b: Bag<T>) {
    println(f"{has(xs.pop())} {has<T>(xs.pop())} {b.has(xs.pop())}")
}

fn <T> deduced(@inout xs: [T], d: T) {
    println(f"{same(xs.pop()) ?? d} {same<T?>(xs.pop()) ?? d}")
}

fn <T> deduced_pointer(@inout ps: [*T], d: *T) -> *T {
    return same(ps.pop()) ?? d
}

fn main() -> i32 {
    var a:  i32    = 5
    var b:  i32    = 7
    var xs: [i32]  = [1, 2]
    var ps: [*i32] = [&a, &a]
    overloaded(&xs, &ps)
    var ys: [i32] = [1, 2]
    declared(&ys, Bag<i32>())
    var zs: [i32] = [5]
    deduced(&zs, 7)
    println(f"{*deduced_pointer(&ps, &b)} {*deduced_pointer(&ps, &b)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK:      2 2 2
// CHECK-NEXT: true true false
// CHECK-NEXT: 5 7
// CHECK-NEXT: 5 7
