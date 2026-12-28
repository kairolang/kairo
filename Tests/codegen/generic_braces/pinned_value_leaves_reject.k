// A field whose type can be neither copied nor moved is built in place, inside
// the constructor braces go through, and so is each value that runs after it.
// A value there cannot leave the function around the braces or a loop, and
// cannot be a view of a temporary: it is an error at that value, in a generic
// body and at a concrete type. Ahead of the field in place, or computed in a
// local first, it is fine.

class Pin {
    pub var v: i32
    fn Pin(self, v: i32) {
        self.v = v
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T> F {
    var a: i32 = 0
    var p: Pin = Pin(0)
    var b: i32 = 0
    fn F(self, n: i32) { }
}

struct <T> F<*T> {
    var a: i32 = 0
    var p: Pin = Pin(0)
    var b: i32 = 0
}

fn <T> after(t: T, n: i32) -> i32 {
    var f = F<T> { a: 1, p: Pin(2), b: ({ if n > 7 { return 100 } n }) }
    return f.b
}

fn <T> inside(t: T, n: i32) -> i32 {
    var f = F<T> { a: 1, p: Pin(({ if n > 7 { return 100 } n })), b: 2 }
    return f.p.v
}

fn <T> ahead(t: T, n: i32) -> i32 {
    var f = F<T> { a: ({ if n > 7 { return 100 } n }), p: Pin(2), b: 3 }
    return f.a
}

fn <T> local(t: T, n: i32) -> i32 {
    var b = ({ if n > 7 { return 100 } n })
    var f = F<T> { a: 1, p: Pin(2), b: b }
    return f.b
}

fn concrete(n: i32) -> i32 {
    var f = F<i32> { a: 1, p: Pin(2), b: ({ if n > 7 { return 100 } n }) }
    return f.b
}

fn main() -> i32 {
    var x: i32 = 5
    return after(1, 2) + after(&x, 2) + inside(1, 2) + ahead(1, 2) + ahead(
        &x,
        2,
    ) + local(1, 2) + concrete(2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GONE
// GONE-NOT: internal compiler error
// GONE-NOT: CL001E
// GONE-NOT: k:42:{{[0-9]+}}: error
// GONE-NOT: k:47:{{[0-9]+}}: error
// CHECK-DAG: k:32:40: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside a constructor
// CHECK-DAG: k:32:29: note [SC116N]: this value's type can be neither copied nor moved
// CHECK-DAG: k:37:29: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside a constructor
// CHECK-DAG: k:37:29: note [SC116N]: its type can be neither copied nor moved
// CHECK-DAG: k:53:42: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside a constructor
