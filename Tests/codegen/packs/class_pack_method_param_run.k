// A method parameter typed over its class's own pack (`Seq<T...>`) has the
// class's arguments once: a receiver binds them, and so does the method's own
// class.

import std::io

class <...E> Seq {
    pub var n: i32
}

class <...T> Table {
    pub var total: i32 = 0

    fn Table(self) { }

    fn take(self, first: Seq<T...>) -> i32 {
        self.total += first.n
        return self.total
    }

    fn both(self, a: Seq<T...>, b: Seq<i32, T...>) -> i32 {
        return a.n * 10 + b.n
    }
}

fn main() -> i32 {
    var two  = Table<i64, bool>()
    var none = Table<>()
    io::println(
        f"{two.take(Seq<i64, bool>{n: 3})} {two.take(Seq<i64, bool>{n: 4})}",
    )

    io::println(f"{two.both(Seq<i64, bool>{n: 5}, Seq<i32, i64, bool>{n: 6})}")
    io::println(f"{none.take(Seq<>{n: 8})}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3 7
// CHECK-NEXT: 56
// CHECK-NEXT: 8
