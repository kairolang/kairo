// An untyped integer literal handed to an overloaded Kairo function, method,
// constructor, operator or subscript reaches the backend exactly typed.
//
// Kairo admits no integer to a `bool`, so `m[0]` over `op [] (usize)` and
// `op [] (bool)` selects the `usize` one. Spelled as a bare `0`, the literal
// is an int to C++, which ties both: an integral and a boolean conversion.
// The `bool` overload is declared second in every pair, so a wrong pick or an
// ambiguity cannot hide behind declaration order. Each failing check returns
// its number.
//
//   - a free function over `usize` / `bool`, `i64` / `bool` and `u8` / `bool`
//   - the same three as a method, then as a constructor, a binary operator
//     and a subscript
//   - a negative literal (`-1`) and a parenthesized one
//   - the `bool` overload still taken by a `bool`, and the `i32` overload
//     taken by an `i32` literal
//   - an overload set with the same parameter types, the const and the
//     non-const `op []`, which keeps the literal as written

fn pick(n: usize) -> i32 { return 1 }
fn pick(b: bool) -> i32 { return 2 }
fn wide(n: i64) -> i32 { return 3 }
fn wide(b: bool) -> i32 { return 4 }
fn tiny(n: u8) -> i32 { return 5 }
fn tiny(b: bool) -> i32 { return 6 }
fn plain(n: i32) -> i32 { return 7 }
fn plain(b: bool) -> i32 { return 8 }

class Cell {
    pub var tag: i32 = 0
    fn Cell(self, n: usize) { self.tag = 10 }
    fn Cell(self, b: bool) { self.tag = 11 }
    fn put(self, n: usize) -> i32 { return 12 }
    fn put(self, b: bool) -> i32 { return 13 }
    fn op + (self, n: u8) -> i32 { return 14 }
    fn op + (self, b: bool) -> i32 { return 15 }
    fn op [] (self, n: usize) -> i32 { return 16 }
    fn op [] (self, b: bool) -> i32 { return 17 }
}

class Pair {
    pub var v: i32 = 0
    fn Pair(self) { }
    fn op [] (const self, n: usize) -> *const i32 { return &self.v }
    fn op [] (self, n: usize) -> *i32 { return &self.v }
}

fn peek(const x: Pair) -> i32 { return x[0] }

fn main() -> i32 {
    if pick(0) != 1 || pick(true) != 2 { return 1 }
    if wide(0) != 3 || wide(-1) != 3 || wide((9)) != 3 || wide(false) != 4 { return 2 }
    if tiny(7) != 5 || tiny(true) != 6 { return 3 }
    if plain(0) != 7 || plain(true) != 8 { return 4 }

    var c = Cell(0)
    if c.tag != 10 || Cell(true).tag != 11 { return 5 }
    if c.put(0) != 12 || c.put(true) != 13 { return 6 }
    if c + 3 != 14 || c + true != 15 { return 7 }
    if c[0] != 16 || c[(0)] != 16 || c[true] != 17 { return 8 }

    var p = Pair()
    p[0] = 21
    if p[0] != 21 || peek(p) != 21 { return 9 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
