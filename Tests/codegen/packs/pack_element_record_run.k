// A local inside `for x in xs` over a type pack whose type is built from the
// element: a record over it (`wrap(a)` returning `Box<T>`), a copy of it, a
// pointer to it. The body runs once per element, so each of them has the
// type of that one element, whatever the pack's other elements are.

class <T> Box {
    pub var v: T
    pub fn <U> tag(self, const u: U) -> i32 { return 1 }
}

fn <T> wrap(x: T) -> Box<T> { return Box<T> { v: x } }
fn <U> boxed(const b: Box<U>) -> i32 { return 1 }
fn <U> one(const x: U) -> i32 { return 1 }

fn <...T> count(...args: T) -> i32 {
    var n = 0
    for a in args {
        var b = wrap(a)
        var c = a
        var p = &a
        n += boxed(b) + one(c) + one(p) + b.tag(a)
    }
    return n
}

fn main() -> i32 {
    var a = count(1)                        // 4
    var b = count(1, 2.5, true, 7u8)        // 16
    return a + b                            // 20
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-NOT: Box<T ...>
// CXX: ::Box<__remove_cvref(decltype(a))> b = {{.*}}wrap(a);
// CXX: __remove_cvref(decltype(a)) c = a;
// CXX: __remove_cvref(decltype(a)) * p

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 20
