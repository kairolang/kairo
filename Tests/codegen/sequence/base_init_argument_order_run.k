// The arguments of a base initializer (`Base::Base(self, f(), g())`) with an
// effect run once each, in the order they are written, before the base is
// built, and the base initializers run in the order they are written.

import std::io::println

var trace: string = ""

fn say(k: i32) -> i32 {
    trace.push_string(f"{k} ")
    return k
}

fn bump(p: *i32) -> i32 {
    *p += 1
    return *p
}

class Two {
    var a: i32
    fn Two(self, x: i32, y: i32) {
        say(100 + x)
        self.a = x * 10 + y
    }
}

class Three {
    var b: i32
    fn Three(self, x: i32, y: i32, z: i32) {
        say(200 + x)
        self.b = x * 100 + y * 10 + z
    }
}

class <T> Box {
    var v: T
    var n: i32
    fn Box(self, v: T, n: i32) {
        self.v = v
        self.n = n
    }
}

class Plain derives Two {
    fn Plain(self) {
        Two::Two(self, say(1), say(2))
        say(3)
    }
}

class Both derives Two, Three {
    fn Both(self) {
        Two::Two(self, say(1), say(2))
        Three::Three(self, say(3), say(4) + say(5), say(6) / say(2))
    }
}

class Counted derives Two {
    fn Counted(self, p: *i32) {
        Two::Two(self, *p, bump(p))
    }
}

class OfBox derives Box<i32> {
    fn OfBox(self) {
        Box<i32>::Box(self, say(7), say(8))
    }
}

fn ck(const order: string, got: i32, want: i32, code: i32) -> i32 {
    var seen = trace.copy()
    var ok   = seen == order && got == want
    if !ok {
        println(f"case {code}: got {got} '{seen}', want {want} '{order}'")
    }

    trace.clear()
    return if (ok) => 0 else => 1
}

fn main() -> i32 {
    var p = Plain()
    var r = ck("1 2 101 3 ", p.a, 12, 1)
    var b = Both()
    r += ck("1 2 101 3 4 5 6 2 203 ", b.a * 1000 + b.b, 12393, 2)
    var n = 4
    var c = Counted(&n)
    r += ck("104 ", c.a, 45, 3)
    var o = OfBox()
    r += ck("7 8 ", o.v * 10 + o.n, 78, 4)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
