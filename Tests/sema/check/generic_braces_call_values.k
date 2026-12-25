// The result of a generic function has the type of the argument that gives it, or
// the one written in the call. A narrower field of a specialization does not take
// it, with a constructor or without, as the same braces on the concrete type do
// not: from a typed argument, through a pointer, in a list, and where no argument
// gives the type.

fn <T> id(t: T) -> T {
    return t
}

fn <T> read(p: *T) -> T {
    return *p
}

fn <T> size(t: T) -> i64 {
    return 5000000000
}

struct <T> Whole { var v: T; var k: i64 }
struct <> Whole<bool> {
    var k: i32
    var v: bool = false
    fn Whole(self, k: i32) {
        self.k = k
    }
}

struct <T> Whole<*T> { var v: *T; var k: i32 }
struct <T> Real { var v: T; var k: f64 }
struct <> Real<bool> {
    var k: f32
    var v: bool = false
    fn Real(self, k: f32) {
        self.k = k
    }
}

struct <T> List { var v: T; var k: [i64; 2] }
struct <T> List<*T> { var v: *T; var k: [i32; 2] }

fn <T> whole(t: T, q: i64) -> Whole<T> {
    return Whole<T> { v: t, k: id(q) }
}

fn <T> real(t: T, q: f64) -> Real<T> {
    return Real<T> { v: t, k: id(q) }
}

fn <T> pointed(t: T, q: i64) -> Whole<T> {
    return Whole<T> { v: t, k: read(&q) }
}

fn <T> added(t: T, q: i64) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + id(q) }
}

fn <T> written(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: id<i64>(3) }
}

fn <T> fixed(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: size(3) }
}

fn <T> listed(t: T, q: i64) -> List<T> {
    return List<T> { v: t, k: [1, id(q)] }
}

fn main() -> i32 {
    var y: i32 = 3
    whole(true, 5000000000)
    whole(&y, 5000000000)
    real(true, 0.1)
    pointed(true, 5000000000)
    added(true, 5000000000)
    written(true)
    fixed(true)
    listed(&y, 5000000000)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK-NOT: error
// CHECK: k:71:5: error [SC028E]: field 'k' of 'Whole<bool>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:72:5: error [SC028E]: field 'k' of 'Whole<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:73:5: error [SC028E]: field 'k' of 'Real<bool>' is a 'f32', and the braces give it a 'f64'
// CHECK-NOT: error
// CHECK: k:74:5: error [SC028E]: field 'k' of 'Whole<bool>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:75:5: error [SC028E]: field 'k' of 'Whole<bool>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:76:5: error [SC028E]: field 'k' of 'Whole<bool>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:77:5: error [SC028E]: field 'k' of 'Whole<bool>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:78:5: error [SC028E]: field 'k' of 'List<*i32>' is a '[i32; 2]', and the braces give it a '[i64; 2]'
// CHECK-NOT: error
