// A tuple, a list or a struct literal as a generic argument of a method, and in
// a specialization's list. A `<` after a field stays a comparison.
struct Point {
    var x: i32
    var y: i32
}

class Pen {
    pub var n: i32
    fn Pen(self, n: i32) { self.n = n }
    fn <eval P: (i32, f32)> pair(const self) -> i32 { return self.n + P.0 }
    fn <eval A: [i32; 2]> list(const self) -> i32 { return self.n + A[0] * A[1] }
    fn <eval P: Point> at(const self) -> i32 { return self.n + P.x - P.y }
    fn <T, eval P: (i32, i32), eval A: [i32; 2]> all(const self, v: T) -> i32 { return P.0 + A[1] }
    fn <T> make(const self) -> i32 { return 2 }
}

class <eval P: Point> Mark { pub static fn id() -> i32 { return 1 } }
class <> Mark<Point { x: 1, y: 2 }> { pub static fn id() -> i32 { return 2 } }

class <eval N: usize> Wide { pub static fn id() -> i32 { return 1 } }
eval BASE = 4
class <> Wide<BASE + 1> { pub static fn id() -> i32 { return 3 } }

fn main() -> i32 {
    var q = Pen(1)
    var m = 9
    var r = q.pair<(3, 1.5)>() + q.list<[2, 3]>()              // 4 + 7
    r += q.at<Point { x: 5, y: 2 }>()                          // 4
    r += q.all<i32, (4, 5), [6, 7]>(1)                         // 11
    r += q.make<Mark<Point { x: 1, y: 2 }>>()                  // 2
    r += Mark<Point { y: 2, x: 1 }>::id() + Mark<Point { x: 2, y: 1 }>::id()   // 2 + 1
    r += Wide<5>::id() + Wide<4>::id()                         // 3 + 1
    r += if q.n < (2) || m > (20) => 1 else => 0               // 1
    if q.n < m { r += 1 }                                      // 1
    return r                                                   // 37
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 37
