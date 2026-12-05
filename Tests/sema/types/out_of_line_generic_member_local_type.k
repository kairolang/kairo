// In `fn <T> Box<T>::m` the `T` declared again after `fn` is Box's, as for a
// method written in the class, also for a type alias in a local struct,
// which is resolved from its declaration scope out of walk order. A local
// type that uses Box's `T` is then SC116E in both methods, never R021E.

class <T> Box {
    var v: T

    pub fn local_named(const self) -> usize

    pub fn local_in_class(const self) -> usize {
        // CHECK-DAG: :[[@LINE+1]]:16: error [SC116E]: 'M' is declared in a body and uses 'T', a generic parameter of 'Box'; that is not yet supported
        struct M {
            type E = T
            var e: Self::E
        }

        return sizeof M
    }
}

fn <T> Box<T>::local_named(const self) -> usize {
    // CHECK-DAG: :[[@LINE+1]]:12: error [SC116E]: 'N' is declared in a body and uses 'T', a generic parameter of 'Box'; that is not yet supported
    struct N {
        type E = T
        var e: Self::E
    }

    return sizeof N
}

fn main() -> i32 {
    var b = Box<i32> { v: 3 }
    return (b.local_named() + b.local_in_class()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOT
// NOT-NOT: {{R021E|Internal Compiler Error}}
