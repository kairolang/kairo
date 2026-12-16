// `T { }` in a body whose bound promises a no-argument constructor builds a
// T as `T()` does, and its type is T, so `t.n` binds on the local. It was an
// internal compiler error in code generation (a dependent initializer left
// untyped). Without the constructor bound it is the bound error at the
// braces (sema/expr_typer/param_named_init_errors.k).

pub interface Defaultable {
    fn Defaultable(self)
}

pub class Counter {
    pub var n: i32 = 5
    pub fn Counter(self) {
        self.n += 4
    }
}

pub struct Plain { pub var n: i32 = 7 }

pub fn <T impl Defaultable> fresh(like: T) -> T {
    return T{}
}

pub fn <T impl Defaultable> held(like: T) -> T {
    var t = T{}
    return t
}

fn main() -> i32 {
    var a = fresh(Counter())
    var p = fresh(Plain())
    var h = held(Counter())
    // 9 + 7 + 9
    return a.n + p.n + h.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-NOT: internal compiler error
// CXX: return T {
// CXX-NEXT: };
// CXX: T t = T {
// CXX-NEXT: };

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 25
