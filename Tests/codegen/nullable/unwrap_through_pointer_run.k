// `unwrap!(p->v)` and `unwrap!(*p)` read the payload where it is: a move-only
// one is read, borrowed, written and handed off without a copy. In a generic
// body the payload moves at the instance that cannot copy it and is copied at
// every other.

import std::io::println

class Own {
    pub var id: i32
    pub fn Own(self, id: i32) {
        self.id = id
    }

    @move fn Own(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

class <T> Box {
    pub var v: T?
    pub fn Box(self, v: T) {
        self.v = v
    }
}

fn peek(const o: Own) -> i32 {
    return o.id
}

fn <T> take(p: *Box<T>) -> T {
    var t = unwrap!(p->v)
    return t
}

fn <T> star(p: *(T?)) -> T {
    return unwrap!(*p)
}

fn bump(p: *Box<Own>) {
    unwrap!(p->v).id += 1
    var *b = &unwrap!(p->v)
    b->id += 10
}

fn store(p: *(i32?)) {
    unwrap!(*p) = 7
}

fn read(p: *const Box<Own>, q: *const (Own?)) -> i32 {
    return peek(unwrap!(p->v)) + unwrap!(*q).id
}

fn main() -> i32 {
    var a = Box<Own>(Own(5))
    bump(&a)
    var o: Own? = Own(100)
    println(f"read {read(&a, &o)} {peek(unwrap!(a.v))}")

    var m = take(&a)
    println(f"moved {m.id}")
    var s = star<Own>(&o)
    println(f"moved {s.id}")

    var n = Box<i32>(3)
    println(f"copied {take(&n)} {unwrap!(n.v)}")
    var k: i32? = 4
    store(&k)
    println(f"copied {star<i32>(&k)} {unwrap!(k)}")

    var h  = Box<Own>(Own(9))
    var *p = &h
    var t  = std::move(unwrap!(p->v))
    println(f"handed {t.id}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      read 116 16
// CHECK-NEXT: moved 16
// CHECK-NEXT: moved 100
// CHECK-NEXT: copied 3 3
// CHECK-NEXT: copied 7 7
// CHECK-NEXT: handed 9
