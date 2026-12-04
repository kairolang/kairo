// `derives` bounds that do not include one another stay unordered, as C++
// leaves them: bounds on two different bases (even when one base derives
// the other), and a negation written in two places, which are two atomic
// constraints. A call both hold for is ambiguous.

class Base {
    pub fn Base(self) {}
}

class Mid derives Base {
    pub fn Mid(self) {}
}

class Leaf derives Mid {
    pub fn Leaf(self) {}
}

fn <T> two(const x: T) -> i32 requires T derives Mid {
    return 1
}

fn <T> two(const x: T) -> i32 requires T derives Base {
    return 2
}

fn <T> neg(const x: T) -> i32 requires !(T derives Base) && sizeof T <= 8 {
    return 3
}

fn <T> neg(const x: T) -> i32 requires !(T derives Base) {
    return 4
}

fn main() -> i32 {
    return two(Leaf()) + neg(3)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: overload_derives_unordered_reject.k:35:12: error [SC064E]: call to 'two' is ambiguous
// CHECK: overload_derives_unordered_reject.k:35:26: error [SC064E]: call to 'neg' is ambiguous
