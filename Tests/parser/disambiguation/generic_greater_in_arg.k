// A `>` or `>>` in a generic argument compares or shifts when what follows it
// cannot follow a closed list and a later `>` closes the list. In a type and
// in an expression alike.

eval WIDE  = 8
eval SMALL = 3

class <eval B: bool> Flag {
    fn Flag(self) { }
    fn get(const self) -> i32 { return if B => 1 else => 0 }
}

class <eval N: usize> Buf {
    var data: [u8; N]
    fn Buf(self) { }
    fn size(const self) -> i32 { return N as i32 }
}

class <T> Cell {
    var v: T
    fn Cell(self, v: T) { self.v = v }
}

class S {
    var n: i32
    fn S(self, n: i32) { self.n = n }
    fn <eval B: bool> pick(const self) -> i32 { return if B => self.n else => 0 }
    fn <eval N: usize> size(const self) -> i32 { return N as i32 }
}

fn <eval B: bool> pick() -> i32 { return if B => 1 else => 0 }
fn <eval N: usize> over() -> i32 { return Flag<N > 8>().get() + pick<N > SMALL>() }

fn declared(a: Flag<WIDE > 4>, b: Buf<WIDE >> 1>) -> Flag<WIDE > SMALL> {
    var c: Flag<true> = a
    var d: Buf<4> = b
    return c
}

fn main() -> i32 {
    var s = S(5)
    var r = over<9>() + over<4>()                               // 2 + 1
    r += declared(Flag<true>(), Buf<4>()).get()                 // 1
    r += Buf<16 >> 2>().size() + Buf<WIDE >> 2 >> 1>().size()   // 4 + 1
    r += pick<WIDE > 4 && SMALL > 2>() + pick<4 > WIDE>()       // 1 + 0
    r += pick<WIDE > -1>() + pick<true && !false>()             // 1 + 1
    r += s.pick<WIDE > 4>() + s.pick<4 > WIDE>()                // 5 + 0
    r += s.size<WIDE >> 2>()                                    // 2
    var c: Cell<Flag<WIDE > 4>> = Cell<Flag<WIDE > 4>>(Flag<true>())
    r += c.v.get()                                              // 1
    var e: Cell<Buf<WIDE >> 1>>? = null
    r += if e == null => 1 else => 0                            // 1
    r += pick<
        WIDE > 4
    >()                                                         // 1
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 22
