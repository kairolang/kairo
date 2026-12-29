// A value a statement keeps to its end, made by a call through a bound, has the
// type the conformer gives it: the interface's parameter, an associated type, a
// requirement of the interface it derives from, and one that `eval` can run

import std::io::println

interface <T> Source {
    fn next(const self) -> T
    eval(maybe) fn size(const self) -> T
}

interface <T> Wide derives Source<T> {
    fn last(const self) -> T
}

interface Items {
    type Item
    fn item(const self) -> Self::Item
    fn both(const self) -> (Self::Item, Self::Item)
}

class Bytes {
    pub fn Bytes(self) { }

    pub fn next(const self) -> u8 {
        return 200
    }

    pub eval(maybe) fn size(const self) -> u8 {
        return 201
    }

    pub fn last(const self) -> u8 {
        return 202
    }
}

class Words {
    pub type Item = f64

    pub fn Words(self) { }

    pub fn next(const self) -> i32 {
        return 700
    }

    pub eval(maybe) fn size(const self) -> i32 {
        return 701
    }

    pub fn last(const self) -> i32 {
        return 702
    }

    pub fn item(const self) -> f64 {
        return 2.5
    }

    pub fn both(const self) -> (f64, f64) {
        return (3.5, 4.5)
    }
}

fn seven() -> i32 {
    return 7
}

fn <A, B> show(const a: A, const b: B) -> string {
    return f"{a} {b}"
}

fn <T, C impl Wide<T>> wide(const c: C, const z: T) {
    println(f"next {show(c.next(), seven())}")
    println(f"size {show(c.size(), seven())}")
    println(f"last {show(c.last(), seven())}")
}

fn <C impl Items> items(const c: C) {
    println(f"item {show(c.item(), seven())}")
    println(f"both {show(c.both().1, seven())}")
}

fn main() -> i32 {
    wide(Bytes(), 1 as u8)
    wide(Words(), 1)
    items(Words())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      next 200 7
// CHECK-NEXT: size 201 7
// CHECK-NEXT: last 202 7
// CHECK-NEXT: next 700 7
// CHECK-NEXT: size 701 7
// CHECK-NEXT: last 702 7
// CHECK-NEXT: item 2.5 7
// CHECK-NEXT: both 4.5 7
