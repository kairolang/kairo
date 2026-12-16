// The elements of a type pack written in the call, `count<i64, u8>(a, b)`:
// one argument for each, converted to it as to any parameter's type. A
// class's pack is written with its type, and its members take it the same way.

fn <T> size_one(x: T) -> usize {
    return sizeof T
}

fn <...T> sizes(...xs: T) -> usize {
    var out: usize = 0
    for x in xs {
        out = out * 100 + size_one(x)
    }

    return out
}

fn <A, ...T> lead(a: A, ...xs: T) -> usize {
    return size_one(a) * 10000 + sizes(xs...)
}

fn <...T> fixed(const ...xs: T) -> usize {
    var out: usize = 0
    for x in xs {
        out = out * 100 + size_one(x)
    }

    return out
}

fn <...T> text(...xs: T) -> string {
    var out = ""
    for x in xs {
        out += f"{x};"
    }

    return out
}

// the element is the enclosing body's parameter
fn <U> through(u: U) -> usize {
    var a = sizes<U>(u)
    return a * 100 + sizes<U, i64>(u, 1)
}

class Box {
    var base: usize = 1

    fn <...T> sizes(self, ...xs: T) -> usize {
        return self.base * 1000000 + lead<u8>(0, xs...)
    }
}

class <...E> Row {
    var n: usize = 0

    fn Row(self, ...xs: E) {
        self.n = sizes(xs...)
    }

    fn add(self, ...xs: E) -> usize {
        return sizes(xs...)
    }

    static fn make(...xs: E) -> usize {
        return sizes(xs...)
    }
}

fn main() -> i32 {
    var small: i32 = 7
    var tiny:  u8  = 3
    if sizes<i32>(1) != 4 {
        return 1
    }

    if sizes<i64, u8>(1, 2) != 801 {
        return 2
    }

    // a variable converts, and stays usable
    if sizes<i64, i32, u64>(small, small, tiny) != 80408 || small != 7 {
        return 3
    }

    if text<i64, f64, string, u16>(small, 1, "two", tiny) != text(
        7 as i64,
        1.0,
        "two",
        3 as u16,
    ) {
        return 4
    }

    if sizes<i64?, i32?>(small as i64, null) != sizes(1 as i64?, 2 as i32?) {
        return 5
    }

    if lead<i64, i64, i32>(small, small, small) != 80804 {
        return 6
    }

    // only the parameter before the pack is written: the rest is deduced
    if lead<i64>(1, small, tiny) != 80401 {
        return 7
    }

    if fixed<i64, i64>(small, 2) != 808 {
        return 8
    }

    if through(small) != 808 {
        return 9
    }

    var b = Box()
    if b.sizes<i64, i16>(small, 2) != 1010802 {
        return 10
    }

    if Row<i64, u8>::make(small, tiny) != 801 {
        return 11
    }

    var r = Row<i64, u8>(small, 1)
    if r.n != 801 || r.add(small, tiny) != 801 {
        return 12
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
