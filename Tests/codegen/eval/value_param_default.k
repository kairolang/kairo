// A generic value parameter's default is a generic argument: a literal, an
// `eval` constant, an expression, one that names the parameters before it.
eval CAP = 6

class <eval N: usize = 4> Buf {
    fn Buf(self) { }
    fn size(const self) -> i32 { return N as i32 }
}

class <T, eval N: usize = CAP, eval M: usize = N * 2> Grid {
    fn Grid(self) { }
    fn size(const self) -> i32 { return (N + M) as i32 }
}

class <eval N: usize, eval BIG: bool = N > 8, eval R: f32 = 0.5> Mode {
    fn Mode(self) { }
    fn get(const self) -> i32 { return (if BIG => 10 else => 20) + (R * 4.0) as i32 }
}

fn main() -> i32 {
    var a: Buf<4> = Buf<>()
    var g: Grid<i32, 6, 12> = Grid<i32>()
    var r = a.size() + Buf<3>().size()                  // 4 + 3
    r += g.size() + Grid<i32, 1>().size()               // 18 + 3
    r += Mode<9>().get() + Mode<3>().get()              // 12 + 22
    r += Mode<3, true, 1.0>().get()                     // 14
    return r                                            // 76
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 76
