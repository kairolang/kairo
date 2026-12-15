// A move-only `T?` as an element, a map value, a field, a tuple element and a
// generic argument: built, stored over, read, popped and looped over, with
// every value freed once.

import std::io

var made:  i32 = 0
var freed: i32 = 0

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) {
        self.id = id
        made += 1
    }

    @move pub fn Tr(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    pub fn op finally(self) {
        if self.id != 0 {
            freed += 1
        }
    }
}

fn id_of(const o: Tr?) -> i32 {
    if o == null {
        return 0
    }

    return o.id
}

fn make(n: i32) -> Tr? {
    if n == 0 {
        return null
    }

    return Tr(n)
}

fn three() -> [Tr?] {
    var v: [Tr?]
    v.push(Tr(1))
    v.push(null)
    v.push(make(3))
    return v
}

fn sum(const v: [Tr?]) -> i32 {
    var n: i32 = 0
    for x in v {
        if x != null {
            n += x.id
        }
    }

    return n
}

class Holder {
    pub var items: [Tr?]
    pub fn Holder(self) {
        self.items = three()
    }
}

struct <T> Bag {
    var items: [T?]
}

fn <T> bag(@move a: T) -> Bag<T> {
    var b        = Bag<T> { items: [] }
    var one:  T? = a
    var none: T? = null
    b.items.push(one)
    b.items.push(none)
    return b
}

fn empty() -> i32 {
    var q: [Tr?]
    return q.size() as i32
}

fn index() {
    var q = three()
    io::println(
        f"index {id_of(q[0])} {id_of(q[1])} {id_of(q[2])} null {q[1] == null}",
    )

    q[1] = Tr(2)
    q[0] = null
    io::println(f"stored {sum(q)}")
}

fn literal() {
    var q: [Tr?] = [Tr(4), null, make(6)]
    io::println(f"literal {q.size()} {sum(q)}")
}

fn pop() {
    var q     = three()
    var last? = q.pop()
    if last? {
        io::println(f"pop {id_of(last)} left {q.size()}")
    }

    q.clear()
    io::println(f"cleared {q.size()}")
}

fn field() {
    var h = Holder()
    h.items.push(Tr(5))
    io::println(f"field {h.items.size()} {sum(h.items)}")
}

fn maps() {
    var m: {string: Tr?} = {}
    m["a"] = Tr(1)
    m["b"] = null
    m["a"] = Tr(7)
    io::println(f"map {m.size()} {id_of(m["a"])} {id_of(m["b"])}")
    var n: {i32: Tr?} = {}
    n[1] = null
    n[2] = Tr(8)
    io::println(f"int map {n.size()} {id_of(n[1])} {id_of(n[2])}")
}

fn nested() {
    var q: [[Tr?]]
    q.push(three())
    q.push(three())
    q[1].push(Tr(9))
    io::println(f"nested {q.size()} {sum(q[0])} {sum(q[1])}")
}

fn arrays() {
    var q: [Tr?; 3] = [Tr(1), null, Tr(2)]
    io::println(f"array {id_of(q[0])} {id_of(q[1])} {id_of(q[2])}")
}

fn tuples() {
    var q: [(i32, Tr?)]
    q.push((1, Tr(3)))
    q.push((2, null))
    io::println(f"tuple {q.size()} {id_of(q[0].1)} {id_of(q[1].1)}")
}

fn generic() {
    var b = bag<Tr>(Tr(5))
    io::println(
        f"generic {b.items.size()} {id_of(b.items[0])} {id_of(b.items[1])}",
    )
}

fn main() -> i32 {
    io::println(f"empty {empty()}")
    index()
    literal()
    pop()
    field()
    maps()
    nested()
    arrays()
    tuples()
    generic()
    io::println(f"left {made - freed}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      empty 0
// CHECK-NEXT: index 1 0 3 null true
// CHECK-NEXT: stored 5
// CHECK-NEXT: literal 3 10
// CHECK-NEXT: pop 3 left 2
// CHECK-NEXT: cleared 0
// CHECK-NEXT: field 4 9
// CHECK-NEXT: map 2 7 0
// CHECK-NEXT: int map 2 0 8
// CHECK-NEXT: nested 2 4 13
// CHECK-NEXT: array 1 0 2
// CHECK-NEXT: tuple 2 3 0
// CHECK-NEXT: generic 2 5 0
// CHECK-NEXT: left 0
