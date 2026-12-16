// An element of an array, of a tuple or of a field is a generic value argument
// like the value it is: of an `eval` constant, of a value parameter, and of a
// parameter whose length or element type the instance gives.
struct Cfg {
    var sizes: [usize; 2]
    var pair:  (usize, bool) = (0, false)
    var inner: Step
}

struct Step {
    var at: usize
    var by: i32
}

struct <T> Row { var cells: [T; 2] }

eval SIZES: [usize; 3]      = [4, 5, 6]
eval GRID: [[usize; 2]; 2]  = [[1, 2], [3, 4]]
eval PAIR: (usize, bool)    = (7, true)
eval CFG: Cfg               = Cfg { sizes: [8, 9], pair: (2, false), inner: Step { at: 3, by: 5 } }
eval STEPS: [Step; 2]       = [Step { at: 1, by: 1 }, Step { at: 6, by: 2 }]
eval FIRST                  = SIZES[0]
eval LAST: usize            = SIZES[2] * 2

class <eval N: usize> Buf {
    fn Buf(self) { }
    fn size(const self) -> i32 { return N as i32 }
}

class <eval B: bool> Flag {
    fn Flag(self) { }
    fn on(const self) -> i32 { return if B => 1 else => 0 }
}

class <T, eval V: T> Val {
    fn Val(self) { }
    fn get(const self) -> T { return V }
}

class <eval A: [usize; 3]> Head {
    fn Head(self) { }
    fn first(const self) -> Buf<A[0]> { return Buf<A[0]>() }
}

fn <eval A: [usize; 3]> second() -> Buf<A[1]> { return Buf<A[1]>() }
fn <eval A: [usize; 3], eval I: usize> at() -> i32 { return Buf<A[I]>().size() }
fn <eval N: usize, eval A: [usize; N]> last() -> i32 { return Buf<A[N - 1]>().size() }
fn <eval A: [usize; 3]> sum() -> i32 { return Buf<(A[0] + A[1] * A[2])>().size() }
fn <eval P: (usize, bool)> pair() -> i32 { return Buf<P.0>().size() + Flag<P.1>().on() }
fn <eval C: Cfg> field() -> i32 { return Buf<C.sizes[1]>().size() + Buf<C.pair.0>().size() }
fn <eval G: [[usize; 2]; 2]> corner() -> i32 { return Buf<G[1][0]>().size() }
fn <eval S: [Step; 2]> step() -> i32 { return Buf<S[1].at>().size() + Val<i32, S[1].by>().get() }
fn <T, eval A: [T; 2]> typed() -> T { return Val<T, A[1]>().get() }
fn <T, eval R: Row<T>> cell() -> T { return Val<T, R.cells[0]>().get() }
fn <eval A: [u8; 2]> wraps() -> i32 { return Buf<(A[0] + A[1])>().size() }
fn <eval A: [usize; 3]> extent() -> usize {
    var a: [u8; A[2]]
    return a.size()
}

fn main() -> i32 {
    // one type for equal values
    var a: Buf<4>       = Buf<SIZES[0]>()
    var b: Buf<5>       = second<SIZES>()
    var c: Buf<FIRST>   = Head<[4, 1, 1]>().first()
    var d: Buf<12>      = Buf<LAST>()
    var e: Buf<9>       = Buf<CFG.sizes[1]>()
    var f: Buf<7>       = Buf<PAIR.0>()
    var r               = a.size() + b.size() + c.size() + d.size() + e.size() + f.size() // 41
    r += at<[1, 2, 3], 2>()                                                              // 3
    r += last<2, [5, 6]>()                                                               // 6
    r += sum<[1, 2, 3]>()                                                                // 7
    r += pair<PAIR>() + pair<(1, false)>()                                               // 8 + 1
    r += field<CFG>()                                                                    // 11
    r += corner<GRID>()                                                                  // 3
    r += step<STEPS>()                                                                   // 8
    r += typed<i32, [1, 2]>() + cell<i32, Row<i32> { cells: [3, 4] }>()                  // 2 + 3
    r += wraps<[200, 60]>()                                                              // 4
    r += extent<SIZES>() as i32                                                          // 6
    return r                                                                             // 103
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 103
