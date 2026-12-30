// `T == i32` compares two types, as `typeof x == i32` does: decided at compile
// time, a type on either side, in a condition, as a value, in a requires clause
// and outside a function body.

import std::io

struct Point {
    var x: i32
}

struct <U> Box {
    var v: U
}

interface Holder {
    type Item
}

struct Bag impl Holder {
    type Item = i64
    var n: i32
}

type Whole = i32

fn <T> code(x: T) -> i32 {
    eval if T == i32 {
        return (x as i32) + 1
    } else if bool == T {
        return 20
    } else if T == Point {
        return 30
    } else if T == Box<i32> {
        return 40
    } else if T == i32? {
        return 50
    } else if T == [i32] {
        return 60
    } else if T == *i32 {
        return 70
    } else if T == (i32, bool) {
        return 80
    } else {
        return 90
    }
}

fn <T> not_whole(x: T) -> i32 {
    eval if T != Whole && !(T == f32) {
        return 1
    }

    return 0
}

fn <A, B> same(a: A, b: B) -> bool {
    return A == B
}

fn <A, B> typeof_same(a: A, b: B) -> bool {
    return typeof a == B
}

fn <T> plain(x: T) -> i32 {
    if T == i32 {
        return 1
    }

    return 0
}

fn <T> item(x: T) -> i32 requires T impl Holder {
    eval if T::Item == i64 {
        return 1
    }

    return 0
}

fn <T> pick(x: T) -> i32 requires T == i32 {
    return 1
}

fn <T> pick(x: T) -> i32 requires T != i32 {
    return 2
}

eval if Whole == i32 {
    fn chosen() -> i32 {
        return 1
    }
} else {
    fn chosen() -> i32 {
        return 2
    }
}

eval if Point == i32 {
    fn other() -> i32 {
        return 1
    }
} else {
    fn other() -> i32 {
        return 2
    }
}

fn main() -> i32 {
    var n    = 7
    var list: [i32] = [1, 2]
    var none: i32? = null
    io::println(f"{code(n)} {code(true)} {code(Point{x: 3})}")
    io::println(f"{code(Box<i32>{v: 1})} {code(none)} {code(list)} {code(&n)} {code((1, true))} {code(2.5)}")
    io::println(f"{not_whole(1)} {not_whole(true)} {not_whole(1.5 as f32)}")
    io::println(f"{same(1, 2)} {same(1, true)} {typeof_same(1, 2)} {typeof_same(1, true)}")
    io::println(f"{plain(1)} {plain(true)} {item(Bag{n: 1})}")
    io::println(f"{pick(1)} {pick(true)} {chosen()} {other()}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 8 20 30
// CHECK-NEXT: 40 50 60 70 80 90
// CHECK-NEXT: 0 1 0
// CHECK-NEXT: true false true false
// CHECK-NEXT: 1 0 1
// CHECK-NEXT: 1 2 1 2
