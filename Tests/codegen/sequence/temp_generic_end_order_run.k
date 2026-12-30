// In a generic body a temporary whose type is the type parameter, or a
// generic class over it, lives to the end of its statement like any other,
// with the type arguments inferred and written. An instance whose type has no
// destructor computes the same values.
// `trace` records each read and destructor in the order they run.

import std::io::println

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
}

interface Numbered {
    fn num(const self) -> i32
    static fn make(n: i32) -> Self
}

class D impl Numbered {
    var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        say(f"~{self.n} ")
    }

    fn num(const self) -> i32 {
        return self.n
    }

    static fn make(n: i32) -> Self {
        return D(n)
    }
}

class Plain impl Numbered {
    var n: i32
    fn Plain(self, n: i32) {
        self.n = n
    }

    fn num(const self) -> i32 {
        return self.n
    }

    static fn make(n: i32) -> Self {
        return Plain(n)
    }
}

class <T> Box {
    var v: T
    var n: i32
    fn Box(self, v: T, n: i32) {
        self.v = v
        self.n = n
    }

    fn op finally(self) {
        say(f"~Box{self.n} ")
    }
}

fn <T impl Numbered> read(const t: T) -> i32 {
    say(f"g{t.num()} ")
    return t.num()
}

fn <T> peek(const b: Box<T>) -> i32 {
    say(f"p{b.n} ")
    return b.n
}

fn h(x: i32) -> i32 {
    say(f"h{x} ")
    return x
}

/// `like` gives `T` to infer.
fn <T impl Numbered> sum(const like: T, a: i32, b: i32) -> i32 {
    return read(T::make(a)) + read<T>(T::make(b))
}

fn <T impl Numbered> inner(const like: T, a: i32, b: i32) -> i32 {
    var x = h(read(T::make(a)) + read(T::make(b)))
    say("end ")
    return x
}

fn <T> boxed(a: T, b: T) -> i32 {
    return peek(Box<T>(a, 1)) + peek(Box<T>(b, 2))
}

fn ck(const want: string, code: i32) -> i32 {
    var got = trace.copy()
    trace.clear()
    if got != want {
        println(f"case {code}: got '{got}', want '{want}'")
        return 1
    }

    return 0
}

fn main() -> i32 {
    var r = 0
    var d = D(9)
    var a = sum(d, 1, 2)
    r += ck("g1 g2 ~2 ~1 ", 1)
    var b = sum<D>(d, 1, 2)
    r += ck("g1 g2 ~2 ~1 ", 2)
    var c = inner(d, 1, 2)
    r += ck("g1 g2 h3 ~2 ~1 end ", 3)
    var e = inner<D>(d, 1, 2)
    r += ck("g1 g2 h3 ~2 ~1 end ", 4)
    var f = boxed(5, 6)
    r += ck("p1 p2 ~Box2 ~Box1 ", 5)
    var i = boxed<i32>(5, 6)
    r += ck("p1 p2 ~Box2 ~Box1 ", 6)

    var p = Plain(9)
    var j = sum(p, 1, 2) + inner<Plain>(p, 1, 2)
    r += ck("g1 g2 g1 g2 h3 end ", 7)
    return r + (if (a + b + c + e + f + i + j == 24) => 0 else => 1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
