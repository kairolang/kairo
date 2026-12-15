// `string?` as an element, a map value, a field, a tuple element and a generic
// argument: built, stored over, read, popped and looped over.

import std::io

fn len_of(const o: string?) -> usize {
    if o == null {
        return 0
    }

    return o.size()
}

fn make(n: i32) -> string? {
    if n == 0 {
        return null
    }

    return "made"
}

fn three() -> [string?] {
    var v: [string?]
    v.push("a")
    v.push(null)
    v.push(make(1))
    return v
}

fn sum(const v: [string?]) -> usize {
    var n: usize = 0
    for x in v {
        if x != null {
            n += x.size()
        }
    }

    return n
}

class Holder {
    pub var items: [string?]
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

fn empty() -> usize {
    var q: [string?]
    return q.size()
}

fn index() {
    var q = three()
    io::println(
        f"index {len_of(q[0])} {len_of(q[1])} {len_of(q[2])} null {q[1] == null}",
    )

    q[1] = "bb"
    q[0] = null
    io::println(f"stored {sum(q)}")
}

fn literal() {
    var q: [string?] = ["abc", null, make(1)]
    io::println(f"literal {q.size()} {sum(q)}")
}

fn pop() {
    var q     = three()
    var last? = q.pop()
    if last? {
        io::println(f"pop {len_of(last)} left {q.size()}")
    }

    q.clear()
    io::println(f"cleared {q.size()}")
}

fn field() {
    var h = Holder()
    h.items.push("abcde")
    io::println(f"field {h.items.size()} {sum(h.items)}")
}

fn maps() {
    var m: {string: string?} = {}
    m["a"] = "x"
    m["b"] = null
    m["a"] = "abcdefg"
    io::println(f"map {m.size()} {len_of(m["a"])} {len_of(m["b"])}")
    var n: {i32: string?} = {}
    n[1] = null
    n[2] = "abcdefgh"
    io::println(f"int map {n.size()} {len_of(n[1])} {len_of(n[2])}")
}

fn nested() {
    var q: [[string?]]
    q.push(three())
    q.push(three())
    q[1].push("abc")
    io::println(f"nested {q.size()} {sum(q[0])} {sum(q[1])}")
}

fn arrays() {
    var q: [string?; 3] = ["a", null, "bb"]
    io::println(f"array {len_of(q[0])} {len_of(q[1])} {len_of(q[2])}")
}

fn tuples() {
    var q: [(i32, string?)]
    q.push((1, "abc"))
    q.push((2, null))
    io::println(f"tuple {q.size()} {len_of(q[0].1)} {len_of(q[1].1)}")
}

fn generic() {
    var b = bag<string>("abcde")
    io::println(
        f"generic {b.items.size()} {len_of(b.items[0])} {len_of(b.items[1])}",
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
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      empty 0
// CHECK-NEXT: index 1 0 4 null true
// CHECK-NEXT: stored 6
// CHECK-NEXT: literal 3 7
// CHECK-NEXT: pop 4 left 2
// CHECK-NEXT: cleared 0
// CHECK-NEXT: field 4 10
// CHECK-NEXT: map 2 7 0
// CHECK-NEXT: int map 2 0 8
// CHECK-NEXT: nested 2 5 8
// CHECK-NEXT: array 1 0 2
// CHECK-NEXT: tuple 2 3 0
// CHECK-NEXT: generic 2 5 0
