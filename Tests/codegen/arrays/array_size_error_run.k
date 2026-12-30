// A conversion to an array of another length, and a list for a run-time
// length that is another, raise ArraySizeError before any element is built.
// The error is caught bare and its fields give both lengths; elements built
// for a length that fits are destroyed once, in reverse.

import std::io::println

var built: i32 = 0

class Tok {
    pub var id: i32

    fn Tok(self) {
        built += 1
        self.id = built
    }

    @move fn Tok(self, other: Self) = delete
    @copy fn Tok(self, other: Self) = delete

    fn op finally(self) {
        println(f"end {self.id}")
    }
}

fn fixed(s: [i32;]) panic -> i32 {
    var a = s as [i32; 4]
    return a[3]
}

fn runtime(s: [string;], n: i32) panic -> usize {
    var a = s as [string; n]
    return a.size()
}

fn list(n: usize) panic -> i32 {
    var a: [i32; n] = [7, 8, 9]
    return a[n - 1]
}

fn repeated(n: usize, m: usize) panic -> usize {
    var a: [i32; n] = [1; m]
    return a.size()
}

fn same(n: usize) -> i32 {
    var a: [i32; n] = [3; n]
    return a[n - 1]
}

fn tokens(n: usize) panic {
    var a: [Tok; n] = [Tok(), Tok()]
    println(f"{a[0].id} {a[1].id}")
}

fn words(n: usize) panic -> string {
    var a: [string; n] = ["x", "y"]
    a[0].push_string(a[1])
    return a[0].copy()
}

fn <T impl Copyable, eval N: usize> generic(const s: [const T;]) panic -> usize {
    var a = s as [T; N]
    return a.size()
}

fn main() -> i32 {
    var v = [1, 2, 3]
    var w = ["a", "b"]
    try {
        println(f"{fixed(v)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    try {
        println(f"{runtime(w, 2)} {runtime(w, 5)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    try {
        println(f"{list(3)}")
    } catch e: ArraySizeError {
        println("no")
    }

    try {
        println(f"{list(2)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    try {
        println(f"{repeated(2, 2)} {repeated(2, 6)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    println(f"{same(4)}")
    try {
        tokens(2)
        tokens(3)
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need} {built}")
    }

    try {
        println(f"{words(2)}")
    } catch e: ArraySizeError {
        println("no")
    }

    try {
        println(f"{generic<string, 2>(w)} {generic<i32, 2>(v)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.exe | %FileCheck %s --match-full-lines
// the error is 16 bytes, which no program can change: not warned about
// QUIET-NOT: SC482W
// CHECK:      3 4
// CHECK-NEXT: 2 5
// CHECK-NEXT: 9
// CHECK-NEXT: 3 2
// CHECK-NEXT: 6 2
// CHECK-NEXT: 3
// CHECK-NEXT: 1 2
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: 2 3 2
// CHECK-NEXT: xy
// CHECK-NEXT: 3 2
