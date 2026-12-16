// A length argument inferred from an array whose own length is a parameter of
// the enclosing body is that parameter, as the written call says: from a value
// parameter, an expression over one and a `sizeof`, through a method, a nested
// array and the function's own recursion. An element type that is a parameter
// is inferred beside it, or alone where the length is a number.

import std::io::println

fn <eval M: usize> length(const a: [i32; M]) -> usize {
    return M
}

fn <T, eval M: usize> first(const a: [T; M]) -> T {
    return a[M - M]
}

fn <eval A: usize, eval B: usize> grid(const a: [[i32; B]; A]) -> usize {
    return A * 10 + B
}

fn <eval M: usize> same(const a: [i32; M], const b: [i32; M]) -> usize {
    return M
}

class Meter {
    fn Meter(self) { }

    pub fn <eval M: usize> of(const self, const a: [i32; M]) -> usize {
        return M
    }

    pub fn <T, eval M: usize> last(const self, const a: [T; M]) -> T {
        return a[M - 1]
    }
}

fn <eval N: usize> written() -> usize {
    var a: [i32; N]
    return length<N>(a)
}

fn <eval N: usize> inferred() -> usize {
    var a: [i32; N]
    var b: [i32; N + 1]
    return length(a) * 100 + length(b) * 10 + Meter().of(a)
}

fn <T, eval N: usize> passed(const x: [T; N]) -> T {
    return first(x)
}

fn <T> sum3(const a: [T; 3]) -> T {
    return a[2]
}

fn <T, eval N: usize> held(const a: *const [T; N]) -> usize {
    return N
}

fn <T> three(const x: [T; 3]) -> T {
    return sum3(x)
}

fn <T, eval N: usize> each(const x: [T; N]) -> T {
    var y: [T; N + 1]
    println(f"{held(&x)} {held(&y)} {first<T, N>(x)}")
    return Meter().last(x)
}

fn <eval N: usize> nested() -> usize {
    var a: [[i32; N]; 2]
    var b: [i32; N]
    return grid(a) * 10 + same(b, b)
}

fn <T> sized(t: T) -> usize {
    var a: [i32; sizeof T]
    return length(a)
}

fn <eval N: usize> again(const a: [i32; N], n: i32) -> usize {
    if n == 0 {
        return N
    }

    return again(a, n - 1)
}

fn main() -> i32 {
    println(f"{written<3>()} {inferred<3>()} {inferred<5>()}")
    println(f"{passed([4, 5])} {passed([1.5])} {nested<3>()}")
    println(f"{sized(1.0)} {again([1, 2, 3, 4], 2)}")
    println(f"{three([7, 8, 9])} {three([0.5, 1.0, 2.5])}")
    println(f"{each([6, 5])}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      3 343 565
// CHECK-NEXT: 4 1.5 233
// CHECK-NEXT: 8 4
// CHECK-NEXT: 9 2.5
// CHECK-NEXT: 2 3 6
// CHECK-NEXT: 5
