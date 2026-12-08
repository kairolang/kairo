// `@unavailable("reason")` makes every use of a function or an `eval`
// constant an error at the use, naming it and the reason, with a note at the
// attribute. The declaration itself is not reported and may be a bare
// signature; a use inside any `@unavailable` declaration is not reported.

// CHECK-DAG: attr_unavailable_uses.k:[[@LINE+1]]:1: note [{{[A-Z0-9]+}}]: 'f' was marked unavailable here
@unavailable("no f here")
fn f(x: i32) -> i32 { return x }

// CHECK-DAG: attr_unavailable_uses.k:[[@LINE+1]]:1: note [{{[A-Z0-9]+}}]: 'sig' was marked unavailable here
@unavailable("bodiless")
fn sig(x: i32) -> i32

// CHECK-DAG: attr_unavailable_uses.k:[[@LINE+1]]:1: note [{{[A-Z0-9]+}}]: 'K' was marked unavailable here
@unavailable("no K") eval K: i32 = 3

class C {
    @unavailable("no m")
    fn m(self) -> i32 { return 1 }
}

struct S { var a: i32 = 0 }

extend S {
    @unavailable("no e")
    fn e(self) -> i32 { return 2 }
}

@unavailable("no g")
fn <T> g(x: T) -> T { return x }

// A family marked together: nothing inside it is reported.
@unavailable("no family")
fn fam() -> i32 { return sig(1) + f(2) + K + fam() + g(5) }

// Declared and never used: nothing is reported.
@unavailable("unused")
fn idle(x: i32) -> i32

fn main() -> i32 {
    var c = C()
    var s = S()
    var fp: fn(i32) -> i32 = f
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-1]]:30: error [SC396E]: 'f' is unavailable: no f here
    return f(1) + sig(2) + K + c.m() + s.e() + g(3) + g<i32>(4) + fp(5)
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-1]]:12: error [SC396E]: 'f' is unavailable: no f here
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-2]]:19: error [SC396E]: 'sig' is unavailable: bodiless
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-3]]:28: error [SC396E]: 'K' is unavailable: no K
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-4]]:{{[0-9]+}}: error [SC396E]: 'm' is unavailable: no m
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-5]]:{{[0-9]+}}: error [SC396E]: 'e' is unavailable: no e
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-6]]:48: error [SC396E]: 'g' is unavailable: no g
    // CHECK-DAG: attr_unavailable_uses.k:[[@LINE-7]]:55: error [SC396E]: 'g' is unavailable: no g
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
