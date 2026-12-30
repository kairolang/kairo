// `[x; n]` into a declared type, its count a generic value parameter or the
// size of a type parameter, so only an instance knows it: written and
// inferred at the call, into a fixed array, a `const`, a vector and at
// compile time. `x` runs once per element, in order, and every element built
// is destroyed once, where the array ends.

import std::io::println

var built: i32 = 0
var ended: i32 = 0

class Tok {
    pub var id: i32

    fn Tok(self) {
        built += 1
        self.id = built
    }

    @move fn Tok(self, other: Self) = delete
    @copy fn Tok(self, other: Self) = delete

    fn op finally(self) {
        ended += 1
    }
}

fn next() -> i32 {
    built += 1
    return built
}

fn sum(const s: [const i32;]) -> i32 {
    var t = 0
    for x in s {
        t += x
    }

    return t
}

fn <eval M: usize> length(const a: [i32; M]) -> usize {
    return M
}

fn <eval N: usize> fill() -> i32 {
    var a: [u8; N] = [1; N]
    return a[N - 1]
}

fn <eval N: usize> order() -> i32 {
    built = 0
    const a: [i32; N] = [next(); N]
    return a[0] * 100 + a[N - 1] * 10 + built
}

fn <T> bytes(t: T) -> usize {
    var a: [u8; sizeof T] = [7; sizeof T]
    var n: usize          = 0
    for i in 0..a.size() {
        n += a[i] as usize
    }

    return n
}

fn <T, eval N: usize> same(const x: [T; N]) -> i32 {
    var a: [i32; N] = [3; N]
    a[0] += 1
    return sum(a) * 10 + length<N>(a) as i32
}

fn <T impl Copyable, eval N: usize> copies(const x: [T; N]) -> T {
    var a: [T; N] = [x[1]; N]
    return a[N - 1]
}

fn <eval N: usize> tokens(stop: bool) -> i32 {
    built = 0
    ended = 0
    for k in 0..2 {
        var a: [Tok; N] = [Tok(); N]
        if stop {
            return a[N - 1].id * 10 + ended
        }
    }

    return built * 10 + ended
}

fn <eval N: usize> text() -> string {
    var a: [string; N] = ["ab".copy(); N]
    a[0].push_string("c")
    return f"{a[0]}{a[N - 1]}"
}

fn <eval N: usize> vector() -> i32 {
    var v: [i32] = [5; N]
    v.push(1)
    return sum(v) * 10 + v.size() as i32
}

fn run_time(n: i32) -> usize {
    built = 0
    var v: [i32] = [next(); n]
    return v.size() * 10 + built as usize
}

eval fn <eval N: usize> folded() -> i32 {
    var a: [i32; N] = [6; N]
    return a[0] + a[N - 1]
}

class <eval N: usize> Ring {
    fn Ring(self) { }

    pub fn fresh(const self) -> i32 {
        var t = 0
        for var a: [i32; N] = [2; N]; t < 10; t += 1 {
            t += a[N - 1]
        }

        return t
    }
}

eval TWELVE = folded<3>()

fn main() -> i32 {
    println(f"{fill<1>()} {fill<300>()} {order<4>()}")
    println(f"{bytes(1)} {bytes(1.0)}")
    println(f"{same([1, 2, 3])} {same(["a", "b"])}")
    println(f"{copies([1, 2, 3])} {copies([1.5, 2.5])}")
    println(f"{tokens<3>(false)} {tokens<3>(true)} {ended}")
    println(f"{text<2>()}")
    println(f"{vector<3>()} {run_time(4)} {run_time(0)}")
    println(f"{TWELVE} {Ring<3>().fresh()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1 1 144
// CHECK-NEXT: 28 56
// CHECK-NEXT: 103 72
// CHECK-NEXT: 2 2.5
// CHECK-NEXT: 66 30 3
// CHECK-NEXT: abcab
// CHECK-NEXT: 164 44 0
// CHECK-NEXT: 12 12
