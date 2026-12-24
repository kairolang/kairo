// A local is moved into a call and a later operand assigns it again, so the
// moved value is bound ahead of the call. It ends once.

import std::io::println

var ends: i32 = 0

/// The value 0 stands for nothing held, every other end is counted.
class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ends += 1
        }
    }

    fn twice(const self, b: Buf, k: i32) -> i32 {
        return b.n + k
    }
}

/// A written move leaves nothing behind.
class Own {
    pub var n: i32

    fn Own(self, n: i32) {
        self.n = n
    }

    @move fn Own(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n != 0 {
            ends += 1
        }
    }
}

class Built {
    pub var k: i32

    fn Built(self, q: i32) {
        var b = Buf(q)
        self.k = take(b, ({ b = Buf(0); 1 }))
    }
}

extend Buf {
    fn beside(const self, b: Buf, k: i32) -> i32 {
        return b.n + k
    }
}

fn take(b: Buf, k: i32) -> i32 {
    return b.n + k
}

fn take_own(b: Own, k: i32) -> i32 {
    return b.n + k
}

fn call(q: i32) -> i32 {
    var b = Buf(q)
    return take(b, ({ b = Buf(0); 1 }))
}

fn leaves(q: i32) -> i32 {
    var b = Buf(q)
    return take(b, ({ b = Buf(0); if q > 7 { return 0 } 1 }))
}

fn loops(q: i32) -> i32 {
    var s = 0
    for var i = 0; i < 2; ++i {
        var b = Buf(q)
        s += take(b, ({ b = Buf(0); if i == 1 { break } 1 }))
    }

    return s
}

fn condition(q: i32) -> i32 {
    var b = Buf(q)
    if take(b, ({ b = Buf(0); 1 })) == q + 1 {
        return ends
    }

    return -1
}

fn method(q: i32) -> i32 {
    var a = Buf(0)
    var b = Buf(q)
    return a.twice(b, ({ b = Buf(0); 1 }))
}

fn extension(q: i32) -> i32 {
    var a = Buf(0)
    var b = Buf(q)
    return a.beside(b, ({ b = Buf(0); 1 }))
}

fn named(q: i32) -> i32 {
    var b = Buf(q)
    return take(b: b, k: ({ b = Buf(0); 1 }))
}

fn closure(q: i32) -> i32 {
    var f = fn () -> i32 {
        var b = Buf(q)
        return take(b, ({ b = Buf(0); 1 }))
    }

    return f()
}

fn written(q: i32) -> i32 {
    var b = Own(q)
    return take_own(b, ({ b = Own(0); 1 }))
}

fn header(q: i32) -> i32 {
    var s = 0
    var b = Buf(q)
    for x in both(b, ({ b = Buf(0); 1 })) {
        s += x
    }

    return s
}

fn both(b: Buf, k: i32) -> [i32] {
    return [b.n, k]
}

fn ck(got: i32, want: i32, ended: i32, code: i32) -> i32 {
    var ok = got == want && ends == ended
    if !ok {
        println(f"case {code}: got {got}, ended {ends} times")
    }

    ends = 0
    return if (ok) => 0 else => 1
}

fn main() -> i32 {
    var r = 0
    r += ck(call(5), 6, 1, 1)
    r += ck(leaves(5), 6, 1, 2)
    r += ck(leaves(9), 0, 1, 3)
    r += ck(loops(5), 6, 2, 4)
    r += ck(condition(5), 1, 1, 5)
    r += ck(method(5), 6, 1, 6)
    r += ck(extension(5), 6, 1, 7)
    r += ck(named(5), 6, 1, 8)
    r += ck(closure(5), 6, 1, 10)
    r += ck(written(5), 6, 1, 11)
    r += ck(header(5), 6, 1, 12)
    var b = Built(5)
    r += ck(b.k, 6, 1, 13)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// The operand is bound to a local, and the parameter takes that local itself.
// IR-LABEL: call(signed int q) noexcept {
// IR: auto [[ORD:__kairo_ord[0-9]+]] =(static_cast< {{.*}}::Buf &&>(b));
// IR: ::take(static_cast< {{.*}}::Buf &&>([[ORD]]),
