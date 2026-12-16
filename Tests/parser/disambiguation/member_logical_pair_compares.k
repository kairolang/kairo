// A `<` after a member has no verdict and is read as generic arguments only
// on speculation. Two comparisons joined by `&&`, `||`, `and` or `or`, with a
// `(` after the second `>`, stay comparisons: `x.f < k && y.f > (k + 1)` is
// not the call `x.f<k && y.f>(k + 1)`. A generic call before the operator
// is still generic.

struct E {
    var imp:   i32
    var first: usize
    var last:  usize
}

class Cell {
    pub var n: i32
    fn Cell(self, n: i32) { self.n = n }
    fn <T> tag(const self) -> i32 { return 1 }
}

fn and_pair(x: E, y: E, k: i32) -> bool { return x.imp < k && y.imp > (k + 1) }
fn or_pair(x: E, y: E, k: i32) -> bool { return x.imp < k || y.imp > (k + 1) }
fn word_and(x: E, y: E, k: i32) -> bool { return x.imp < k and y.imp > (k + 1) }
fn word_or(x: E, y: E, k: i32) -> bool { return x.imp < k or y.imp > (k + 1) }

fn through_ptr(a: *E, b: *E, k: i32) -> bool { return a->imp < k && b->imp > (k + 1) }

fn chain(es: *[E; 2], k: usize, n: usize) -> bool {
    if k >= n || (*es)[k].imp < 0 || (*es)[k].first > (*es)[k - 1].last + 1 {
        return true
    }

    return false
}

fn main() -> i32 {
    var lo = E { imp: 1, first: 5, last: 9 }
    var hi = E { imp: 9, first: 2, last: 3 }
    var c  = Cell(1)
    var r  = 0
    if and_pair(lo, hi, 3) { r += 1 }              // 1 < 3 && 9 > 4
    if or_pair(hi, lo, 3) { r += 2 }               // 9 < 3 and 1 > 4: both false
    if or_pair(lo, lo, 3) { r += 4 }               // 1 < 3
    if word_and(lo, hi, 3) { r += 8 }              // as and_pair
    if word_or(hi, hi, 3) { r += 16 }              // 9 > 4
    if through_ptr(&lo, &hi, 3) { r += 32 }        // as and_pair
    var es = [hi, lo]
    if chain(&es, 1, 2) { r += 64 }                // 5 > 3 + 1
    if c.tag<i32>() > 0 || r > (1) { r += 128 }    // the generic call stays generic
    return r                                       // 253
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 253
