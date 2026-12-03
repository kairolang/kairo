// Once one segment of an out-of-line qualifier names its type parameters,
// every generic segment must (R074E); the fix-it writes them.

class <T> Outer {
    pub class <U> Inner {
        pub fn f(self)
    }
}

// CHECK: :[[@LINE+1]]:18: error [R074E]: 'Inner' is generic: its out-of-line qualifier names its parameters too, as 'Inner<U>'
fn <T> Outer<T>::Inner::f(self) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
