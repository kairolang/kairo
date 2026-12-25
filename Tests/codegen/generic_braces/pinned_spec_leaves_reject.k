// A value that can be neither copied nor moved is built in place by the braces of
// an aggregate, and a value after it may leave the function. A specialization
// with a constructor evaluates both inside that constructor, where neither can
// leave: only the instance it serves is refused, where it is used.

class Pin {
    pub var v: i32
    fn Pin(self, v: i32) {
        self.v = v
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T> H { var a: i32 = 0; var p: Pin = Pin(0); var b: i32 = 0 }
struct <T> H<*T> {
    var a: i32 = 0
    var p: Pin = Pin(0)
    var b: i32 = 0
    fn H(self, n: i32) { }
}

fn <T> after(t: T, n: i32) -> i32 {
    var h = H<T> { a: 1, p: Pin(2), b: ({ if n > 7 { return 100 } n }) }
    return h.b
}

fn <T> ahead(t: T, n: i32) -> i32 {
    var h = H<T> { a: ({ if n > 7 { return 100 } n }), p: Pin(2), b: 3 }
    return h.a
}

fn aggregate() -> i32 {
    return after(1, 2) + ahead(1, 2)
}

fn constructed(x: *i32) -> i32 {
    return after(x, 2)
}

fn before_it(x: *i32) -> i32 {
    return ahead(x, 2)
}

fn main() -> i32 {
    var x: i32 = 5
    return aggregate() + constructed(&x) + before_it(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK-NOT: error
// CHECK: k:39:{{[0-9]+}}: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside the constructor of 'H<*i32>'
// CHECK: k:25:{{[0-9]+}}: note
// CHECK: this value's type can be neither copied nor moved
// CHECK-NOT: error
