// An eval call or eval constant in a computed value keeps the generic
// arguments written on any name of its path, not only the one right before
// it: `Outer<i64>::Inner::sz()` is computed by the Inner of Outer<i64>,
// `Outer<i32>::Gin<i64>::sz()` by the Gin<i64> of Outer<i32>, and
// `Outer<i64>::Inner::sz()` and `Outer<i16>::Inner::sz()` are two different
// lengths. The same holds for an eval constant (`Outer<i64>::Inner::K`),
// through an alias of the nested instance (`OI::sz()`) or of the outer one
// (`OO::Inner::sz()`), on a third level (`Outer<i64>::Inner::Deep::sz()`),
// and for `Outer<T>::Inner::sz()` in a generic body (one length per
// instance).

class <T> Outer {
    class Inner {
        eval K: usize = sizeof(T)

        eval static fn sz() -> usize {
            return sizeof(T)
        }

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

type OI = Outer<i64>::Inner
type OO = Outer<i64>

fn <T> last_of() -> i32 {
    var a: [i32; Outer<T>::Inner::sz()]
    a[Outer<T>::Inner::sz() - 1] = 5
    return a[Outer<T>::Inner::sz() - 1]
}

fn main() -> i32 {
    var a: [i32; Outer<i64>::Inner::sz()]    = [1, 2, 3, 4, 5, 6, 7, 8]
    var b: [i32; Outer<i16>::Inner::sz()]    = [1, 2]
    var c: [i32; Outer<i32>::Gin<i64>::sz()] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
    var d: [i32; Outer<i16>::Gin<i8>::sz()]  = [1, 2, 3]
    var e: [i32; Outer<i64>::Inner::K]       = [1, 2, 3, 4, 5, 6, 7, 8]
    var f: [i32; OI::sz()]                   = [1, 2, 3, 4, 5, 6, 7, 8]
    var g: [i32; OO::Inner::sz()]            = [1, 2, 3, 4, 5, 6, 7, 8]
    var h: [i32; Outer<i64>::Inner::Deep::sz()] = [
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ]
    var x = a[7] + b[1] + c[11] + d[2] + e[7] + f[7] + g[7] + h[15]
    return x + last_of<i16>() + last_of<i64>() - 75
    // 8 + 2 + 12 + 3 + 8 + 8 + 8 + 16 + 5 + 5 == 75
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// No eval call is spelled through the bare class template.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE-NOT:  ::nested_generic_call_extent::Outer::Inner::
// BARE-NOT:  ::nested_generic_call_extent::Outer::template Gin
// BARE-NOT:  ::nested_generic_call_extent::Outer::Gin

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
