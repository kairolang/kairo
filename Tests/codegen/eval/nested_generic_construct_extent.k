// An eval class nested in a generic one, built as an argument of an eval
// call in a computed value, is the class of the instance written before it:
// `Outer<i32>::Gin<i64>(1)` builds the Gin<i64> of Outer<i32>, and
// `Outer<i16>::Gin<i8>(1)` a different class with a different value. A
// non-generic class nested in a generic one (`Outer<i64>::Inner(2)`) is
// read through the outer instance the same way. Each constructor folds
// both instances' parameters into its value, so a lost or swapped
// argument changes a length. `wide` and `inner_wide` read a nullable, which
// Sema does not compute: their calls stay calls.

class <T> Outer {
    class <U> Gin {
        pub var n: usize
        eval fn Gin(self, n: usize) {
            self.n = n + sizeof(T) + sizeof(U) * 2
        }
    }

    class Inner {
        pub var n: usize
        eval fn Inner(self, n: usize) {
            self.n = n + sizeof(T)
        }
    }
}

eval fn wide(g: Outer<i32>::Gin<i64>) -> usize {
    var m: usize? = g.n
    return m ?? 0
}

eval fn small(g: Outer<i16>::Gin<i8>) -> usize {
    return g.n
}

eval fn inner_wide(g: Outer<i64>::Inner) -> usize {
    var m: usize? = g.n
    return m ?? 0
}

eval fn inner_small(g: Outer<i16>::Inner) -> usize {
    return g.n
}

fn main() -> i32 {
    var a: [i32; wide(Outer<i32>::Gin<i64>(1))] = [
        1,  2,  3,  4,  5,  6,  7,  8,
        9,  10, 11, 12, 13, 14, 15, 16,
        17, 18, 19, 20, 21,
    ]

    var b: [i32; small(Outer<i16>::Gin<i8>(1))]     = [1, 2, 3, 4, 5]
    var c: [i32; inner_wide(Outer<i64>::Inner(2))]  = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    var d: [i32; inner_small(Outer<i16>::Inner(2))] = [1, 2, 3, 4]
    return a[20] + b[4] + c[9] + d[3] - 40
    // a: 1 + 4 + 8 * 2 == 21, b: 1 + 2 + 1 * 2 == 5,
    // c: 2 + 8 == 10, d: 2 + 2 == 4; 21 + 5 + 10 + 4 == 40
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-DAG:  ::nested_generic_construct_extent::wide( ::nested_generic_construct_extent::Outer<{{[^>]*}}>::{{(template )?}}Gin<{{[^>]*}}>(1))]
// IR-DAG:  ::nested_generic_construct_extent::inner_wide( ::nested_generic_construct_extent::Outer<{{[^>]*}}>::Inner(2))]

// No construction is spelled through the bare class template.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE-NOT:  ::nested_generic_construct_extent::Outer::

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
