// An object that an arm of a `match` makes for a call is a temporary, which the
// constructor of a specialization cannot keep to the end of the statement for the
// fields it builds after it: no such instance is built.

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        self.n = -1
    }

    @move fn Buf(self, other: Self) = delete
}

class Pin {
    pub var n: i32

    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

fn read(const b: Buf) -> i32 {
    return b.n
}

struct <T> H { var p: Pin = Pin(0); var c: i32 = 0 }
struct <T> H<*T> {
    var p: Pin = Pin(0)
    var c: i32 = 0
    fn H(self, n: i32) { }
}

fn <T> two(t: T, q: i32) -> i32 {
    var h = H<T> { p: Pin(4), c: read(match q { case 9 => Buf(5) default => Buf(1) }) }
    return h.c
}

fn <T> three(t: T, q: i32) -> i32 {
    var h = H<T> {
        p: Pin(4),
        c: read(
            match q {
                case 9  => Buf(5)
                case 8  => Buf(6)
                default => Buf(1)
            },
        ),
    }

    return h.c
}

fn aggregate() -> i32 {
    return two(1, 9) + three(1, 9)
}

fn main() -> i32 {
    var x: i32 = 5
    return two(&x, 9) + three(&x, 9) + aggregate()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe

// CHECK: :42:{{[0-9]+}}: error [{{SC116E|CL001E}}]
// CHECK: :47:{{[0-9]+}}: error [{{SC116E|CL001E}}]
