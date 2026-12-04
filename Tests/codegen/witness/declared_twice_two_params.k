// One generic conformance over two parameters, declared by the class
// (`class <A, B> Pair impl I`) and again by the extension that supplies its
// member under other names (`extend <X, Y> Pair<X, Y> impl I`), is one
// conformance with one witness: the program builds, and a bounded call on a
// Pair<i32, f64> goes through it. A second interface that only an
// extension declares keeps its own witness beside it.

pub interface I {
    fn sum(const self) -> i32
}

pub interface J {
    fn first(const self) -> i32
}

pub class <A, B> Pair impl I {
    pub var a: i32 = 3
    pub var b: i32 = 4
    fn Pair(self) { }
}

extend <X, Y> Pair<X, Y> impl I {
    pub fn sum(const self) -> i32 { return self.a + self.b }
}

extend <X, Y> Pair<X, Y> impl J {
    pub fn first(const self) -> i32 { return self.a }
}

pub fn <T impl I> total(x: T) -> i32 { return x.sum() }

pub fn <T impl J> head(x: T) -> i32 { return x.first() }

fn main() -> i32 {
    var p = Pair<i32, f64>()
    var q = Pair<u8, u8>()
    return total(p) + head(q)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 10
