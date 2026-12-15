// A struct or a tuple as a generic value parameter. The argument is a literal
// or an `eval` constant; fields are read in declaration order and a default
// fills an omitted one, so equal values are one type however they are written.
struct Point {
    var x: i32
    var y: i32 = 7
}

struct Line {
    var from: Point
    var to:   Point
    var w:    f32
    var tag:  [u8; 3]
}

struct <T> Pair {
    var a: T
    var b: T
}

// Stored in another order than written, with an array and a `bool` nothing
// sets by default.
struct Mixed {
    var a: u8
    var b: i64
    var c: u8
    var d: [u8; 2]
    var e: bool
}

eval ORIGIN = Point { x: 3, y: 4 }
eval EDGE   = Line { from: ORIGIN, to: Point { x: 5 }, w: 0.5, tag: [1, 2, 3] }
eval SPAN: (i32, bool) = (4, true)

class <eval P: Point> At {
    fn At(self) { }
    fn sum(const self) -> i32 { return P.x + P.y }
}

class <eval L: Line> Draw {
    fn Draw(self) { }
    fn len(const self) -> i32 { return L.to.x - L.from.x + L.tag[2] as i32 }
    fn start(const self) -> i32 { return At<L.from>().sum() }
}

class <eval S: (i32, bool)> Span {
    fn Span(self) { }
    fn get(const self) -> i32 { return if S.1 => S.0 else => 0 }
}

fn <T, eval P: Pair<T>> first() -> T { return P.a }
fn <eval M: Mixed> mixed() -> i32 {
    return if M.a == 1 && M.b == 2 && M.c == 3 && M.d[0] == 4 && M.d[1] == 5 && M.e => 8 else => 0
}
fn <eval N: i32> same() -> i32 { return At<Point { x: N, y: N + 1 }>().sum() }

fn main() -> i32 {
    var a: At<Point { y: 4, x: 3 }> = At<ORIGIN>()      // one type
    var b: At<Point { x: 3 }>       = At<Point { x: 3, y: 7 }>()
    var r                           = a.sum() + b.sum() // 7 + 10
    r += Draw<EDGE>().len() + Draw<EDGE>().start()      // 5 + 7
    var s: Span<SPAN> = Span<(4, true)>()
    r += s.get() + Span<(9, false)>().get()             // 4 + 0
    r += first<i32, Pair<i32> { a: 6, b: 1 }>()         // 6
    r += same<2>()                                      // 5
    r += mixed<Mixed { a: 1, b: 2, c: 3, d: [4, 5], e: true }>()   // 8
    return r                                            // 52
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 52
