// A class value in braces of a generic body, or a default the braces leave out
// that runs between their values, is built in its field. An aggregate does so
// beside a value that leaves the function or uses a temporary. A specialization
// with a constructor evaluates that value inside the constructor, where it can do
// neither: only the instance it serves is refused, where it is used.

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        self.n = -1
    }

    @move fn Buf(self, other: Self) = default
    fn size(const self) -> i32 {
        return self.n
    }
}

struct <T> One { var a: Buf = Buf(0); var k: i32 = 0 }
struct <T> One<*T> {
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn One(self, n: i32) { }
}

fn say(n: i32) -> i32 {
    return n
}

struct <T> Mid { var a: i32 = 0; var b: i32 = say(2); var c: i32 = 0 }
struct <T> Mid<*T> {
    var a: i32 = 0
    var b: i32 = say(2)
    var c: i32 = 0
    fn Mid(self, n: i32) { }
}

fn may(n: i32) panic(Bad) -> i32 {
    if n > 7 {
        panic Bad { }
    }

    return n
}

fn <T> moved(t: T, n: i32) -> i32 {
    var b = Buf(n)
    var x = One<T> { a: b, k: ({ if n > 7 { return 0 } n }) }
    return x.k
}

fn <T> made(t: T, n: i32) panic(Bad) -> i32 {
    var x = One<T> { a: Buf(n), k: may(n) }
    return x.k
}

fn <T> measured(t: T, n: i32) -> i32 {
    var x = One<T> { a: Buf(n), k: Buf(3).size() }
    return x.k
}

fn <T> between(t: T, n: i32) -> i32 {
    var x = Mid<T> { a: 1, c: ({ if n > 7 { return 0 } n }) }
    return x.c
}

fn aggregate() panic(Bad) -> i32 {
    return moved(1, 2) + made(1, 2) + measured(1, 2) + between(1, 2)
}

fn in_moved(x: *i32) -> i32 {
    return moved(x, 2)
}

fn in_made(x: *i32) panic(Bad) -> i32 {
    return made(x, 2)
}

fn in_measured(x: *i32) -> i32 {
    return measured(x, 2)
}

fn in_between(x: *i32) -> i32 {
    return between(x, 2)
}

fn main() -> i32 {
    var x: i32 = 5
    return (try aggregate() catch => 0) + in_moved(&x) + (try in_made(&x) catch => 0) + in_measured(
        &x,
    ) + in_between(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK-DAG: k:82:{{[0-9]+}}: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside the constructor of 'One<*i32>'
// CHECK-DAG: k:58:{{[0-9]+}}: note
// CHECK-DAG: k:58:{{[0-9]+}}: note{{.*}}this value makes an object, and the constructor evaluates it
// CHECK-DAG: k:86:{{[0-9]+}}: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside the constructor of 'One<*i32>'
// CHECK-DAG: k:63:{{[0-9]+}}: note
// CHECK-DAG: k:63:{{[0-9]+}}: note{{.*}}this value makes an object, and the constructor evaluates it
// CHECK-DAG: k:90:{{[0-9]+}}: error [SC116E]: a value that uses a temporary is not yet supported in braces that build a field in place inside the constructor of 'One<*i32>'
// CHECK-DAG: k:68:{{[0-9]+}}: note
// CHECK-DAG: k:68:{{[0-9]+}}: note{{.*}}this value makes an object, and the constructor evaluates it
// CHECK-DAG: k:94:{{[0-9]+}}: error [SC116E]: a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside the constructor of 'Mid<*i32>'
// CHECK-DAG: k:73:{{[0-9]+}}: note
// CHECK-DAG: k:40:{{[0-9]+}}: note{{.*}}the braces leave this field out, and its default runs between their values, so the constructor evaluates it
// CHECK-NOT: error
