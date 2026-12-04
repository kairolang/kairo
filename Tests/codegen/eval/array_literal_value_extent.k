// A list literal that is a fixed array over a value-parameter extent, in a
// field default, a local, a nested element and a computed extent, at
// instances it fills exactly (one reached through another generic): no
// diagnostic, and the program runs.

class <eval N: usize> A {
    pub var a: [i32; N] = [1, 2, 3]
}

class <eval N: usize> B {
    pub var b: [i32; N + 1] = [1, 2]
}

fn <eval N: usize> f() -> i32 {
    var x: [[i32; N]; 2] = [[1, 2], [3, 4]]
    return x[1][0]
}

fn <eval M: usize> g() -> i32 {
    var a = A<M>()
    return a.a[0]
}

fn main() -> i32 {
    var a = A<3>()
    var b = B<1>()
    return a.a[2] + b.b[1] + f<2>() + g<3>() // 3 + 2 + 3 + 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|InterfaceEmitter}}
// RUN: %t.exe; test $? -eq 9
