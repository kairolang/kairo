// Constraints order overloads only when the emitted C++ template heads
// carry them, so clang orders the same pair the same way. A `derives` test
// is in the head as one concept, so a `derives` clause beats none and
// `impl I && derives B` beats `impl I`.

interface Shout {
    fn shout(const self) -> i32
}

class Base {
    pub fn Base(self) {}
}

class Der derives Base {
    pub fn Der(self) {}

    pub fn shout(const self) -> i32 {
        return 1
    }
}

fn <T> a(const x: T) -> i32 requires T derives Base {
    return 1
}

fn <T> a(const x: T) -> i32 {
    return 2
}

fn <T> b(const x: T) -> i32 requires T impl Shout && T derives Base {
    return 10
}

fn <T> b(const x: T) -> i32 requires T impl Shout {
    return 20
}

fn main() -> i32 {
    var d = Der()
    return a(d) + b(d)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
