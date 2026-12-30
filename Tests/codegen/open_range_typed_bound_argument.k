// An open range with a typed bound takes the RangeTo or RangeFrom its
// parameter asks for, as `..4` does: a variable, a call, a nullable proven
// non-null, and a generic parameter inferred from the bound or written.

fn upto(r: RangeTo<usize>) -> usize = r.end
fn onward(r: RangeFrom<usize>) -> usize = r.begin
fn <T> end_of(r: RangeTo<T>) -> T = r.end
fn count() -> usize = 6

fn main() -> i32 {
    var n: usize = 3
    var k: usize? = 5
    var w: u64 = 9

    if upto(..n) != 3 { return 1 }
    if upto(..=count()) != 6 { return 2 }
    if onward(n..) != 3 { return 3 }
    if end_of(..w) != 9 { return 4 }
    if end_of<u64>(..w) != 9 { return 5 }
    if k? {
        if upto(..k) != 5 { return 6 }
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
