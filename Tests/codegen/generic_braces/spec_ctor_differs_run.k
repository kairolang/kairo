// Only some declarations of a generic record have a constructor or keep a
// field unset. One generic body builds every instance, each value in the field
// of its name.

import std::io::println

struct <T> Own {
    var a: i32 = 0
    var b: i32 = 0
    fn Own(self, n: i32) {
        self.a = n
    }
}

struct <T> Own<*T> { var a: i32 = 0; var b: i32 = 0 }

struct <T> Spec { var a: i32 = 0; var b: i32 = 0 }
struct <T> Spec<*T> {
    var b: i32 = 0
    var a: i32 = 0
    fn Spec(self, n: i32) {
        self.a = n
    }
}

struct <T> Keep { var a: i32 = 0; var ok: bool; var b: i32 = 0 }
struct <T> Keep<*T> { var b: i32 = 0; var a: i32 = 0; var ok: bool = false }

struct <T> Both { var a: i32 = 0; var p: *i32; var b: i32 = 0 }
struct <T> Both<*T> { var b: i32 = 0; var a: i32 = 0; var p: *i32 }

fn <T> own(t: T) -> i32 {
    var f = Own<T> { a: 1, b: 2 }
    return f.a * 10 + f.b
}

fn <T> spec(t: T) -> i32 {
    var f = Spec<T> { a: 1, b: 2 }
    return f.a * 10 + f.b
}

fn <T> keep(t: T) -> string {
    var f = Keep<T> { a: 1, b: 2, ok: true }
    return f"{f.a} {f.b} {f.ok}"
}

fn <T> both(t: T, q: *i32) -> i32 {
    var f = Both<T> { a: 1, b: 2, p: q }
    return f.a * 100 + f.b * 10 + *f.p
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"own {own(x)} {own(&x)}")
    println(f"spec {spec(x)} {spec(&x)}")
    println(f"keep {keep(x)} {keep(&x)}")
    println(f"both {both(x, &x)} {both(&x, &x)}")
    return 0
}

// OUT: own 12 12
// OUT-NEXT: spec 12 12
// OUT-NEXT: keep 1 2 true 1 2 true
// OUT-NEXT: both 125 125

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
