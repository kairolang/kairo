// Comparisons and closed lists that a `>` in a generic argument must not
// change: two comparisons joined by an operator, a cast's type followed by an
// operator, a list that ends its line, and a `>` before a `(`.

eval WIDE = 8

struct S {
    var f: i32
}

class <eval N: usize> Num {
    var v: i32
    fn Num(self, v: i32) { self.v = v }
    fn op - (const self, o: i32) -> i32 { return self.v - o }
}

extend i32 {
    fn <eval N: usize> op as (const self) -> Num<N> { return Num<N>(*self) }
}

fn <eval N: usize> f(x: i32) -> i32 { return x + N as i32 }
fn both(a: bool, b: bool) -> i32 { return (if a => 1 else => 0) + (if b => 2 else => 0) }

fn main() -> i32 {
    var x = S { f: 1 }
    var n = 2
    var m = 9
    var k = 5
    var r = if x.f < n && m > 8 && k > (2) => 1 else => 0       // 1
    r += if x.f < n || m > 10 || k > (9) => 1 else => 0         // 1
    r += if x.f < n & 3 && m >> 1 > (3) => 1 else => 0          // 1
    r += both(x.f < n, m > 8)                                   // 3
    r += both(x.f < n, m > -8)                                  // 3
    r += if n < m && m > WIDE => 1 else => 0                    // 1
    r += if f<WIDE>(1) > 8 => 1 else => 0                       // 1
    r += if f<(WIDE > 4) as usize>(1) > (1) => 1 else => 0      // 1
    var a: Num<4> = Num<4>(7)
    var b = -1
    r += if a - 3 > (b) => 1 else => 0                          // 1
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 13
