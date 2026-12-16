// What a generic body cannot refuse still compiles: a branch that tests the
// parameter, an equality the declaration requires, a base a bound names, a
// present `T?`, and a view of the same elements.

import std::io

class Base {
    pub var n: i32
    pub fn Base(self, n: i32) { self.n = n }
}

class Derived derives Base {
    pub fn Derived(self, n: i32) { Base::Base(self, n) }
}

class <U> Box {
    pub var v: U
    pub fn Box(self, v: U) { self.v = v }
}

struct <U> Pair { pub var v: U }

fn <U> branch(x: U) -> i32 {
    eval if typeof U == i32 {
        var p = Pair<i32> { v: x }
        return p.v
    } else {
        return 0
    }
}

fn <U> branch_box(x: Box<i32>) -> i32 {
    eval if typeof U == i32 {
        var b: Box<U> = x
        return b.v as i32
    } else {
        return 0
    }
}

fn <U, V> equated(x: Box<V>) -> Box<U> requires __builtin_is_same<U, V>() { return x }
fn <B, D derives B> up(p: *D) -> *B { return p }
fn <U> present(x: Box<U>) -> Box<U>? { return x }
fn <U> count(xs: [const U;]) -> usize { return xs.size() }
fn <U> view(const xs: [U]) -> usize { return count(xs) }

fn main() -> i32 {
    var d  = Derived(7)
    var *b = up<Base, Derived>(&d)
    var q  = present(Box<i32>(5)) ?? Box<i32>(0)
    std::println(f"{branch(3)} {branch(3u8)} {branch_box<i32>(Box<i32>(4))} {branch_box<u8>(Box<i32>(4))}")
    std::println(f"{equated<i32, i32>(Box<i32>(6)).v} {b->n} {q.v} {view([1, 2, 3])}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 3 0 4 0
// CHECK-NEXT: 6 7 5 3
