// A list literal over a value-parameter extent is counted only in the body
// an instance takes. A<2> is an explicit specialization and B<3, *i32>,
// C<2, *i32> are served by partial specializations: the primary's literal,
// which would not fit at those arguments, is never theirs. D<U, 2> is a use
// inside g, which no instance reaches. No diagnostic, and the program runs.

class <eval N: usize> A {
    pub var a: [i32; N] = [1, 2, 3]
}

class <> A<2> {
    pub var a: [i32; 2] = [1, 2]
}

class <eval N: usize, T> B {
    pub var a: [i32; N] = [1, 2]
}

class <P> B<3, *P> {
    pub var b: [i32; 3] = [4, 5, 6]
}

class <eval N: usize, P> C {
    pub var c: [i32; N] = [1]
}

class <P> C<2, *P> {
    pub var c: [i32; 2] = [7, 8]
}

class <T, eval N: usize> D {
    pub var d: [i32; N] = [1, 2, 3]
}

fn <U> g() -> i32 {
    var x = D<U, 2>()
    return 0
}

fn main() -> i32 {
    var a  = A<2>()
    var a3 = A<3>()
    var b  = B<3, *i32>()
    var c  = C<2, *i32>()
    var c1 = C<1, i32>()
    var d  = D<i32, 3>()
    return a.a[1] + a3.a[2] + b.b[2] + c.c[1] + c1.c[0] + d.d[2] // 2 + 3 + 6 + 8 + 1 + 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|InterfaceEmitter}}
// RUN: %t.exe; test $? -eq 23
