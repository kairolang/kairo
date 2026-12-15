// A generic value argument that begins with a name: parenthesized, where it
// parses as a type only up to the operator, and cast with `as`.

eval WIDE  = 8
eval DEPTH = 2

class <eval N: usize> Arr {
    var data: [u8; N]
    fn Arr(self) { }
    fn size(const self) -> i32 { return N as i32 }
}

class <T> Cell {
    var v: T
    fn Cell(self, v: T) { self.v = v }
}

fn <eval N: usize> twice() -> i32 { return Arr<(N * 2)>().size() }
fn <eval N: usize> add(x: i32) -> i32 { return x + N as i32 }

fn main() -> i32 {
    var a: Arr<(WIDE + 1)> = Arr<9>()
    var r = a.size()                                        // 9
    r += Arr<(WIDE - DEPTH) * 2>().size()                   // 12
    r += Arr<WIDE as usize>().size()                        // 8
    r += Arr<(WIDE + 1) as usize>().size()                  // 9
    r += add<(WIDE + DEPTH)>(1) + twice<3>()                // 11 + 6
    var c: Cell<(i32, i32)> = Cell<(i32, i32)>((1, 2))      // a type still
    var d: Cell<(i32)> = Cell<i32>(3)
    return r + c.v.1 + d.v                                  // 2 + 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 60
