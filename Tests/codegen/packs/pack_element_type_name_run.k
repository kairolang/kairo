// In the body of `eval for a in args` over `...args: T` the name `T` is the
// type of the argument the body runs for, wherever a type is written: a
// variable's type and one built from it, a call's type argument, a compiler intrinsic's,
// a closure's parameter, a cast, `sizeof`, `impl` and `typeof`. `T...` is
// still the whole list there, also as arguments for a parameter that is no
// pack.

import std::io

interface N { fn n(const self) -> i32 }
extend i32 impl N { fn n(const self) -> i32 { return 7 } }

struct <U> Box { var v: U }
class <...E> Seq { pub var n: i32 }

fn <U> size() -> i32 { return sizeof U as i32 }
fn <A, ...B> first_size() -> i32 { return sizeof A as i32 }

fn <...T> variables(...args: T) {
    eval for a in args {
        var b: T = a
        var p: *T = &b
        var q: T? = b
        var x: Box<T> = Box<T> { v: b }
        io::println(f"{b} {*p} {q ?? b} {x.v} {sizeof b}")
    }
}

fn <...T> arguments(...args: T) {
    eval for a in args {
        var s = Seq<T...> { n: size<T>() }
        io::println(f"{size<T>()} {sizeof T} {s.n} {first_size<T...>()}")
    }
}

fn <...T> facts(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        if __builtin_is_same<T, i32>() { n += 1 }
        if __builtin_is_same<T, bool>() { n += 10 }
        eval if typeof T == i32 { n += 100 }
        eval if typeof a == T { n += 1000 }
        eval if T impl N { n += 10000 }
    }
    return n
}

fn <...T> closures(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        var f = fn (x: T, y: T) -> i32 { return (sizeof x + sizeof y) as i32 }
        n += f(a, a as T)
    }
    return n
}

// one loop in another: `T` is the inner loop's argument
fn <...T> nested(...args: T) -> string {
    var s = ""
    eval for a in args {
        s.push_string(f"{size<T>()}:")
        eval for b in args { s.push_string(f"{size<T>()}") }
        s.push_string(f":{size<T>()} ")
    }
    return s
}

class <...T> Pair {
    pub fn Pair(self) { }
    // two packs: each loop has its own
    pub fn <...U> run(self, ...args: U) -> i32 {
        var n: i32 = 0
        eval for a in args {
            var b: U = a
            n += size<U>() + sizeof b as i32
        }
        return n
    }
}

fn main() -> i32 {
    variables(5, true)
    arguments(5, true, 2.5)
    io::println(f"{facts(5, true)}")
    io::println(f"{closures(5, true)}")
    io::println(nested(5, true))
    var p = Pair<i64, i64>()
    io::println(f"{p.run(5, true)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      5 5 5 5 4
// CHECK-NEXT: true true true true 1
// CHECK-NEXT: 4 4 4 4
// CHECK-NEXT: 1 1 1 4
// CHECK-NEXT: 8 8 8 4
// CHECK-NEXT: 12111
// CHECK-NEXT: 10
// CHECK-NEXT: 4:41:4 1:41:1
// CHECK-NEXT: 10
