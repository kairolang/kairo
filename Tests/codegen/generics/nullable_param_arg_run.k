// In a generic body a value of the parameter type, or `null`, converts to a
// `T?` parameter as a concrete one does: where the receiver or the written
// type arguments fix the parameter, at every instance, a move-only value moved
// once.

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

struct <T> Pair {
    var a: T
    var b: T
}

fn <T> has(x: T?) -> i32 {
    return if (x?) => (1) else => 0
}

fn <T> has_const(const x: T?) -> i32 {
    return if (x?) => (1) else => 0
}

fn <T> has_moved(@move x: T?) -> i32 {
    return if (x?) => (1) else => 0
}

fn <T> has_ptr(p: *T?) -> i32 {
    return if (p?) => (1) else => 0
}

fn <T> has_pair(p: Pair<T>?) -> i32 {
    return if (p?) => (1) else => 0
}

fn <T> has_vec(v: [T]?) -> i32 {
    return if (v?) => (1) else => 0
}

fn <T> second(x: T, y: T?) -> i32 {
    return if (y?) => (1) else => 0
}

fn <T> pick(x: T) -> i32 {
    return 1
}

fn <T> pick(x: T?) -> i32 {
    return 2
}

class <T> Bag {
    pub var q: [T?]
    pub fn Bag(self) { }
    pub fn put(self, v: T?) {
        self.q.push(v)
    }

    pub fn add(self, a: T) {
        self.put(a)
        self.put(null)
    }

    pub fn add_direct(self, a: T) {
        self.q.push(a)
    }
}

class <T> Cell {
    pub var v: T?
    pub fn Cell(self, v: T?) {
        self.v = v
    }

    pub fn op + (self, o: T?) -> i32 {
        return if (o?) => (1) else => 10
    }
}

fn <T> fill(a: T) -> i32 {
    var q: [T?]
    q.push(a)
    q.push(null)
    return (if (q[0]?) => (10) else => 0) + (if (q[1]?) => (1) else => 0) + q.size() as i32 * 100
}

fn <T> again(a: T) -> T {
    var q: [T?]
    q.push(a)
    q.push(a)
    return a
}

fn <T> calls(a: T) -> i32 {
    return has<T>(a) * 10 + has<T>(null)
}

fn <T> modes(a: T, b: T) -> i32 {
    return has_const<T>(a) * 100 + has_moved<T>(b) * 10 + has_moved<T>(null)
}

fn <T> shapes(a: T, b: T) -> i32 {
    var x: T   = a
    var v: [T]
    return has_ptr<T>(&x) * 100 + has_vec<T>(v) * 10 + has_pair<T>(
        Pair<T> { a: x, b: b },
    )
}

fn <T> follows(a: T) -> i32 {
    return second(a, null)
}

fn <T> bagged(a: T, b: T) -> i32 {
    var bag = Bag<T>()
    bag.add(a)
    bag.put(b)
    bag.put(null)
    return bag.q.size() as i32
}

fn <T> direct(a: T) -> i32 {
    var bag = Bag<T>()
    bag.add_direct(a)
    return bag.q.size() as i32
}

fn <T> celled(a: T, b: T) -> i32 {
    var c = Cell<T>(a)
    var d = Cell<T>(null)
    return (c + b) * 100 + (if (c.v?) => (10) else => 0) + (if (d.v?) => (1) else => 0)
}

fn <T> mapped(a: T) -> i32 {
    var m: {i32: T?}
    m[1] = a
    m[2] = null
    return m.size() as i32 * 100 + (if (m[1]?) => (10) else => 0) + (if (m[2]?) => (1) else => 0)
}

fn <T> overloads(a: T) -> i32 {
    var n: T? = null
    return pick<T>(a) * 10 + pick<T>(n)
}

fn main() -> i32 {
    io::println(f"fill {fill(4)} {fill("abc")} {fill(Tr(1))}")
    io::println(f"again {again(5)} {again(2.5)}")
    io::println(f"calls {calls(4)} {calls("abc")} {calls(Tr(2))}")
    io::println(f"modes {modes(4, 5)} {modes(true, false)}")
    io::println(f"shapes {shapes(4, 5)} {shapes(2.5, 3.5)}")
    io::println(f"follows {follows(4)} {follows("abc")}")
    io::println(
        f"bagged {bagged(4, 5)} {bagged("abc", "d")} {bagged(Tr(3), Tr(4))}",
    )

    io::println(f"direct {direct(4)} {direct(Tr(5))}")
    io::println(
        f"celled {celled(4, 5)} {celled("abc", "d")} {celled(Tr(6), Tr(7))}",
    )

    io::println(f"mapped {mapped(4)} {mapped("abc")} {mapped(Tr(8))}")
    io::println(f"overloads {overloads(4)} {overloads("abc")}")

    // A null `i32?` is the present value of an `(i32?)?`.
    var none: i32? = null
    io::println(f"nested {fill<i32?>(none)} {calls<i32?>(none)}")
    io::println(f"left {made - freed} of {made}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      fill 210 210 210
// CHECK-NEXT: again 5 2.5
// CHECK-NEXT: calls 10 10 10
// CHECK-NEXT: modes 110 110
// CHECK-NEXT: shapes 111 111
// CHECK-NEXT: follows 0 0
// CHECK-NEXT: bagged 4 4 4
// CHECK-NEXT: direct 1 1
// CHECK-NEXT: celled 110 110 110
// CHECK-NEXT: mapped 210 210 210
// CHECK-NEXT: overloads 12 12
// CHECK-NEXT: nested 210 10
// CHECK-NEXT: left 0 of 8
