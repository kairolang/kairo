// A static requirement returning or taking `Self`, named as a value through
// a bounded parameter (`var f = A::make`), has `A` for `Self` in its type,
// as the call `A::make(..)` does. A method requirement named the same way
// is no value (SC094E).

interface I {
    static fn make(n: usize) -> Self
    static fn merge(a: Self, b: Self) -> Self
    fn get(self) -> usize
}

class M impl I {
    pub var v: usize
    fn M(self, v: usize) { self.v = v }
    static fn make(n: usize) -> M { return M(n) }
    static fn merge(a: M, b: M) -> M { return M(a.v + b.v) }
    fn get(self) -> usize { return self.v }
}

fn <A impl I> go() -> usize {
    var f = A::make
    var g = A::merge
    var x: A = f(3)
    return g(x, f(4)).get()
}

fn main() -> i32 {
    return if (go<M>() == 7) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: sed -e 's/var f = A::make$/var f = A::make; var h = f(1).get/' %s > %t.neg.k
// RUN: { %kairo %t.neg.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG: error [SC094E]: 'f(1).get' is a function, not a value here; call it

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
