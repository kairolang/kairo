// `@always_inline` stands on a function or a method that has a body every
// caller can see: a file-local function, a `pub inline` one, a generic one
// (its body goes to every caller already), a static or plain method, a
// function local to another. A call of it, and a call of a recursive
// function from it, are fine; only a path back to itself is not.

@always_inline
fn add(a: i32, b: i32) -> i32 { return a + b }

@always_inline
pub inline fn twice(x: i32) -> i32 { return add(x, x) }

@always_inline
pub fn <T> pick(c: bool, a: T, b: T) -> T {
    if c { return a }
    return b
}

fn count(n: i32) -> i32 {
    if n <= 0 { return 0 }
    return 1 + count(n - 1)
}

@always_inline
fn counted(n: i32) -> i32 { return count(n) }

class Box {
    var v: i32 = 4

    @always_inline
    fn get(const self) -> i32 { return self.v }

    @always_inline
    static fn make() -> i32 { return 3 }
}

fn main() -> i32 {
    @always_inline
    fn local(n: i32) -> i32 { return n - 1 }

    var b = Box()
    var r = twice(2) + pick(true, 1, 2) + counted(2) + b.get() + Box::make() + local(1)
    return r - 14
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
