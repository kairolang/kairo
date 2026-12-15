// A tuple or an array of bare names is an argument either way: `(N, M)` and
// `[N; 2]` are values where the names are, and types where they are types.
enum Color { Red, Green }
struct Box { var data: [i32; 2] }
struct Grid { var rows: [[i32; 2]; 2] }
struct <T> Row { var cells: [T; 2] }

eval WIDE: usize      = 6
eval TALL: usize      = 7
eval DATA: [i32; 2]   = [1, 2]

class <eval P: (usize, usize)> Span {
    fn Span(self) { }
    fn area(const self) -> i32 { return (P.0 * P.1) as i32 }
}

class <eval A: [usize; 1]> One {
    fn One(self) { }
    fn get(const self) -> i32 { return A[0] as i32 }
}

class <eval A: [usize; 2]> Two {
    fn Two(self) { }
    fn sum(const self) -> i32 { return (A[0] + A[1]) as i32 }
}

class <eval A: [(usize, usize); 2]> Spans {
    fn Spans(self) { }
    fn last(const self) -> i32 { return A[1].1 as i32 }
}

class <eval C: [Color; 1]> Paint {
    fn Paint(self) { }
    fn green(const self) -> i32 { return if C[0] == Color::Green => 1 else => 0 }
}

class <eval B: Box> Keep {
    fn Keep(self) { }
    fn last(const self) -> i32 { return B.data[1] }
}

class <eval G: Grid> Deep {
    fn Deep(self) { }
    fn sum(const self) -> i32 { return G.rows[0][0] + G.rows[1][1] }
}

class <T, eval R: Row<T>> Cells {
    fn Cells(self) { }
    fn last(const self) -> T { return R.cells[1] }
}

class <T> Hold {
    var v: T
    fn Hold(self, v: T) { self.v = v }
}

fn <eval N: usize, eval M: usize> span() -> Span<(N, M)> { return Span<(N, M)>() }
fn <eval N: usize> one() -> One<[N]> { return One<[N]>() }
fn <eval N: usize> two() -> Two<[N; 2]> { return Two<[N; 2]>() }
fn <eval N: usize, eval M: usize> spans() -> i32 { return Spans<[(N, M); 2]>().last() }
fn <eval C: Color> paint() -> i32 { return Paint<[C]>().green() }
fn <eval A: [i32; 2]> keep() -> Keep<Box { data: A }> { return Keep<Box { data: A }>() }
fn <eval A: [i32; 2]> deep() -> i32 { return Deep<Grid { rows: [A, A] }>().sum() }
fn <T, eval A: [T; 2]> cells() -> T { return Cells<T, Row<T> { cells: A }>().last() }
fn <T> pair(a: T, b: T) -> T {
    var h = Hold<(T, T)>((a, b))
    var l = Hold<[T; 2]>([a, b])
    return h.v.0 + l.v[1]
}

fn main() -> i32 {
    // one type for equal values
    var a: Span<(2, 3)>              = span<2, 3>()
    var b: Span<(WIDE, TALL)>        = span<6, 7>()
    var c: One<[4]>                  = one<4>()
    var d: One<[WIDE]>               = One<[6]>()
    var e: Two<[5, 5]>               = two<5>()
    var f: Two<[TALL; 2]>            = Two<[7, 7]>()
    var g: Keep<Box { data: [1, 2] }> = keep<DATA>()
    var r                            = a.area() + b.area()     // 6 + 42
    r += c.get() + d.get()                                     // 4 + 6
    r += e.sum() + f.sum()                                     // 10 + 14
    r += spans<1, 9>()                                         // 9
    r += paint<Color::Green>() + Paint<[Color::Red]>().green() // 1 + 0
    r += g.last() + deep<[3, 4]>()                             // 2 + 7
    r += cells<i32, [1, 5]>()                                  // 5
    r += pair<i32>(1, 2)                                       // 3
    return r                                                   // 109
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 109
