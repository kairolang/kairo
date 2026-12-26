// `T` as an argument of a pack parameter: in the body of `eval for a in args`
// over `...args: T` it is the type of the argument the body runs for, and
// `T...` is the whole list, in a call, a type and a construction alike.
// Outside the loop both are the whole list. `which` says which list came.

import std::io

class <...E> Seq {
    pub fn Seq(self) { }
    pub fn list(const self) -> i32 { return which<E...>() }
    pub static fn mk(...xs: E) -> i32 { return which<E...>() }
}

fn <...L> which() -> i32 {
    if __builtin_is_same<Seq<L...>, Seq<i32>>() { return 1 }
    if __builtin_is_same<Seq<L...>, Seq<bool>>() { return 2 }
    if __builtin_is_same<Seq<L...>, Seq<i32, bool>>() { return 3 }
    if __builtin_is_same<Seq<L...>, Seq<i32, i32>>() { return 4 }
    if __builtin_is_same<Seq<L...>, Seq<bool, i32, bool>>() { return 5 }
    if __builtin_is_same<Seq<L...>, Seq<i32, i32, bool>>() { return 6 }
    return 0
}

fn <...L> given(...xs: L) -> i32 { return which<L...>() }
fn <...L> take(s: *Seq<L...>) -> i32 { return which<L...>() }

fn <...T> calls(...args: T) {
    eval for a in args {
        io::println(f"{which<T>()} {which<T...>()} {which<i32, T>()} {which<T, T...>()} {given<T>(a)}")
    }

    io::println(f"{which<T>()} {which<T...>()}")
}

fn <...T> types(...args: T) {
    eval for a in args {
        var one: Seq<T> = Seq<T>()
        var all: Seq<T...> = Seq<T...>()
        var p: *Seq<T> = &one
        io::println(f"{one.list()} {all.list()} {p->list()} {Seq<T>::mk(a)} {take(&one)} {take<T>(&one)}")
    }

    var after = Seq<T>()
    io::println(f"{after.list()}")
}

fn <...T> nested(...args: T) {
    eval for a in args {
        var s = f"{which<T>()}:"
        eval for b in args {
            var in_ = Seq<T>()
            s.push_str(f"{which<T>()}{in_.list()}{which<T...>()} ")
        }

        s.push_str(f":{which<T>()}")
        io::println(s)
    }
}

fn main() -> i32 {
    calls(5, true)
    types(5, true)
    nested(5, true)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      1 3 4 6 1
// CHECK-NEXT: 2 3 3 5 2
// CHECK-NEXT: 3 3
// CHECK-NEXT: 1 3 1 1 1 1
// CHECK-NEXT: 2 3 2 2 2 2
// CHECK-NEXT: 3
// CHECK-NEXT: 1:113 223 :1
// CHECK-NEXT: 2:113 223 :2
