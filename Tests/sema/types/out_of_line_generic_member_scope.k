// A plain `fn Box::m` (no arguments in the qualifier) on a generic class
// does not see Box's `T`: the out-of-line form declares the parameters again
// after `fn` (`fn <T> Box<T>::m`). The answer is the same whatever order the
// definition's types are resolved in: in the walk, after a caller above the
// definition, and for a type alias in a local struct, which is resolved
// from its declaration scope out of walk order.

class <T> Box {
    var v: T

    pub fn get(const self) -> T
    pub fn peek(const self) -> i32
    pub fn local_plain(const self) -> usize
}

fn user() -> i32 {
    var b = Box<i32> { v: 3 }
    return b.peek()
}

// CHECK-DAG: :[[@LINE+1]]:28: error [R021E]: unknown type name 'T'
fn Box::get(const self) -> T = self.v

fn Box::peek(const self) -> i32 {
    // CHECK-DAG: :[[@LINE+1]]:12: error [R021E]: unknown type name 'T'
    var x: T = self.v
    return 1
}

fn Box::local_plain(const self) -> usize {
    struct L {
        // CHECK-DAG: :[[@LINE+1]]:18: error [R021E]: unknown type name 'T'
        type E = T
        var e: Self::E
    }

    return sizeof L
}

fn main() -> i32 {
    return user()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOICE
// NOICE-NOT: Internal Compiler Error
