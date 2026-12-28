// Braces of a generic body in every place a body can stand: a method with
// parameters of its own, a method of a plain record nested in a generic, a
// nested record's field, a closure, a branch Kairo leaves to the instance, a
// partial of a union. Each value is in the field of its name, and one with
// a labelled loop, a 'try' or a 'match' in it is written once.

import std::io::println

struct <T> D {
    var a: i32 = 0
    var b: i32 = 0
    fn D(self, n: i32) { }
}

struct <T> D<*T> {
    var b: i32 = 0
    var a: i32 = 0
    fn D(self, n: i32) { }
}

struct <> D<bool> {
    var b: i32 = 0
    var a: i32 = 0
    fn D(self, n: i32) { }
}

struct <T> P { var a: i32 = 1; var k: i32 = 2 }
struct <T> P<*T> { var p: *i32; var a: i32 = 1; var k: i32 = 2 }

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn may(n: i32) panic(Bad) -> i32 {
    if n < 0 {
        panic Bad { }
    }

    return n
}

class <T> Box {
    pub var t: T
    fn Box(self, t: T) {
        self.t = t
    }

    fn <U> m(const self, u: U) -> D<T> {
        return D<T> { a: 1, b: 2 }
    }

    class In {
        pub var k: i32 = 0
        fn In(self) { }
        fn m(const self) -> D<T> {
            return D<T> { a: 1, b: 2 }
        }
    }
}

struct <T> Q {
    struct In { var d: D<T> = D<T> { a: 1, b: 2 } }
}

fn <T> closure(t: T) -> i32 {
    var g = fn () -> i32 {
        var d = D<T> { a: 1, b: 2 }
        return d.a * 10 + d.b
    }

    return g()
}

eval fn <T> small() -> bool {
    return sizeof(T) == 1
}

fn <T> guarded(t: T) -> i32 {
    eval if small<T>() {
        var d = D<T> { a: 1, b: 2 }
        return d.a * 10 + d.b
    } else {
        return 0
    }
}

union <T> U { var a: i32; var b: i64 }
union <T> U<*T> { var a: i32; var z: i64 }

fn <T> of_union(t: *T) -> i64 {
    var u = U<*T> { z: 7 }
    return unsafe u.z
}

fn <T> label(t: T, n: i32) -> i32 {
    var x = P<T> {
        a: ({
            var s = 0
            outer: for var i: i32 = 0; i < 3; ++i {
                for var j: i32 = 0; j < 3; ++j {
                    if j == n {
                        continue outer
                    }

                    s += 1
                }
            }

            s
        }),
        k: 5,
    }

    return x.a * 10 + x.k
}

fn <T> tries(t: T, n: i32, m: i32) -> i32 {
    var x = P<T> { a: try may(n) + may(m) catch => 9, k: 5 }
    return x.a * 10 + x.k
}

fn <T> matches(t: T, n: i32) -> i32 {
    var x = P<T> {
        a: match n {
            case 1  => 3
            case 2  => 6
            default => 4
        },
        k: 5,
    }

    return x.a * 10 + x.k
}

fn main() -> i32 {
    var x: i32 = 5
    var b      = Box<*i32>(&x)
    var r      = b.m(1.5)
    println(f"{r.a} {r.b}")
    var i = Box<*i32>::In()
    var s = i.m()
    println(f"{s.a} {s.b}")
    var q = Q<*i32>::In { }
    println(f"{q.d.a} {q.d.b}")
    println(f"{closure(&x)} {guarded(true)} {of_union(&x)}")
    println(f"{label(1, 1)} {label(&x, 1)}")
    println(f"{tries(1, 1, 2)} {tries(&x, 1, -2)}")
    println(f"{matches(1, 1)} {matches(&x, 3)}")
    return 0
}

// OUT: 1 2
// OUT-NEXT: 1 2
// OUT-NEXT: 1 2
// OUT-NEXT: 12 12 7
// OUT-NEXT: 35 35
// OUT-NEXT: 35 95
// OUT-NEXT: 35 45

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
