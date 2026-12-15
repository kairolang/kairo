// What a `T?` takes in a generic body: a `T`, `null` and a `T?`, at a
// constructor, a struct literal, a store, a field and a return. In a branch
// that tests the parameters, the value the instance gives them.

import std::io

struct <T> Box {
    var v: T?
}

class <T> Cell {
    pub var v: T?
    fn Cell(self, v: T?) {
        self.v = v
    }
}

fn <T> there(const v: T?) -> i32 {
    return if v? => 1 else => 0
}

fn <T impl Copyable> cells(a: T, n: T?) -> i32 {
    var x = Cell<T>(a)
    var y = Cell<T>(null)
    var z = Cell<T>(n)
    return there<T>(x.v) * 100 + there<T>(y.v) * 10 + there<T>(z.v)
}

fn <T impl Copyable> boxes(a: T, n: T?) -> i32 {
    var b   = Box<T> { v: a }
    var out = there<T>(b.v) * 1000
    b.v = null
    out += there<T>(b.v) * 100
    b.v = n
    out += there<T>(b.v) * 10
    b.v = a
    return out + there<T>(b.v)
}

fn <T impl Copyable> stores(a: T, n: T?) -> i32 {
    var v: [T?]      = [null, a, a]
    var m: {i32: T?}
    v[0] = a
    v[1] = null
    v[2] = n
    m[0] = a
    m[1] = null
    m[2] = n
    var out = 0
    for i in 0 as usize .. 3 {
        out = out * 10 + there<T>(v[i])
    }

    return out * 10 + m.size() as i32
}

fn <T> back(a: T, n: T?, k: i32) -> T? {
    if k == 0 {
        return a
    }

    if k == 1 {
        return null
    }

    return n
}

fn <T, U> tested(a: U, b: T) -> T {
    eval if typeof U == typeof T {
        return a
    } else {
        return b
    }
}

fn <T, U> tested_null(a: U) -> T? {
    eval if typeof T == typeof U {
        return a
    } else {
        return null
    }
}

fn main() -> i32 {
    io::println(f"cells {cells(4, 5)} {cells(2.5, null)}")
    io::println(f"boxes {boxes(4, 5)} {boxes(true, null)}")
    io::println(f"stores {stores(4, 5)} {stores(2.5, null)}")
    var x? = back(4, 6, 0)
    var y? = back(4, 6, 1)
    var z? = back(4, 6, 2)
    io::println(f"back {x ?? 0} {y ?? 0} {z ?? 0}")
    var p = tested<i32, i32>(1, 2)
    var q = tested<i32, bool>(true, 2)
    io::println(f"tested {p} {q}")
    var r? = tested_null<i32, i32>(7)
    var s? = tested_null<i32, bool>(true)
    io::println(f"null {r ?? 0} {s ?? 0}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: cells 101 100
// CHECK-NEXT: boxes 1011 1001
// CHECK-NEXT: stores 1013 1003
// CHECK-NEXT: back 4 0 6
// CHECK-NEXT: tested 1 2
// CHECK-NEXT: null 7 0
