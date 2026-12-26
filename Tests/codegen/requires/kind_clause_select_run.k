// Overloads told apart by what kind of type the argument is: a clause that
// asks `__builtin_is_integral`, `__builtin_is_floating_point` or
// `__builtin_is_pointer` is decided for a concrete type, with the answer the
// backend gives, so exactly one candidate is viable. A `bool` and a `char`
// are integral, an enum and a struct are none of the three.

enum Mode {
    Idle,
    Busy,
}

struct Pair {
    var a: i32 = 1
    var b: i32 = 2
}

fn <T> kind(const x: T) -> i32 requires __builtin_is_integral<T>() {
    return 1
}

fn <T> kind(const x: T) -> i32 requires __builtin_is_floating_point<T>() {
    return 10
}

fn <T> kind(const x: T) -> i32 requires __builtin_is_pointer<T>() {
    return 100
}

fn <T> kind(const x: T) -> i32 requires !__builtin_is_integral<T>()
    && !__builtin_is_floating_point<T>()
    && !__builtin_is_pointer<T>() {
    return 1000
}

// A clause that is false leaves the overload that has none.
fn <T> whole(const x: T) -> i32 requires __builtin_is_integral<T>() {
    return 1
}

fn <T> whole(const x: T) -> i32 {
    return 2
}

// Open in the body: T is decided where the body is used.
fn <T> number(const x: T) -> i32 requires __builtin_is_integral<T>() || __builtin_is_floating_point<T>() {
    return 5
}

fn <T> relay(const x: T) -> i32 {
    return number(x)
}

class <T> Cell {
    pub var v: T

    pub fn Cell(self, v: T) {
        self.v = v
    }

    pub fn grow(self) -> i32 requires __builtin_is_integral<T>() {
        return 7
    }
}

fn main() -> i32 {
    var n     = 3
    var *p    = &n
    var s     = Pair {}
    var total = kind(n) + kind(true) + kind('x') + kind(n as u8) // 4
    total += kind(1.5) + kind(1.5 as f32) // 20
    total += kind(p)                      // 100
    total += kind(Mode::Busy) + kind(s)   // 2000
    total += whole(1.5)                   // 2
    total += relay(n) + relay(1.5)        // 10
    var c = Cell<u16>(4)
    total += c.grow() // 7
    return total - 2143
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
