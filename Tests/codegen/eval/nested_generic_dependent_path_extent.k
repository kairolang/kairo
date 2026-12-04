// A computed value or call whose path is a record nested in a generic one,
// in a generic body, names its member through the instance on every level:
// `Outer<T>::Inner::Deep::sz()` two levels down, `Outer<T>::Inner::K` an
// eval constant, `Outer<T>::Gin<i8>::sz()` a generic nested record, as an
// array length and as an ordinary call. Each length is one per instance.

class <T> Outer {
    class Inner {
        eval K: usize = sizeof(T)

        class Deep {
            eval static fn sz() -> usize {
                return sizeof(T) * 2
            }
        }
    }

    class <U> Gin {
        eval static fn sz() -> usize {
            return sizeof(T) + sizeof(U)
        }
    }
}

fn <T> deep_of() -> i32 {
    var a: [i32; Outer<T>::Inner::Deep::sz()]
    var k: [i32; Outer<T>::Inner::K]
    var g: [i32; Outer<T>::Gin<i8>::sz()]
    a[Outer<T>::Inner::Deep::sz() - 1] = 3
    k[Outer<T>::Inner::K - 1]          = 1
    g[Outer<T>::Gin<i8>::sz() - 1]     = 1
    return a[Outer<T>::Inner::Deep::sz() - 1] + k[sizeof(T) - 1] + g[sizeof(T)]
}

fn main() -> i32 {
    // 3 + 1 + 1 at each instance
    return deep_of<i16>() + deep_of<i64>() - 10
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
