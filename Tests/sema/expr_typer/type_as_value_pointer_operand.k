// A type under a prefix `*`, `unsafe *` or `&` where a value is required is
// SC094E with no `()` fix-it: `*T()` would deref a temporary, and the type was
// meant as a pointer type. A bare record name keeps its `()` fix-it. A pointer
// element type qualified through an imported module (`T::T`, `C::C` from
// `A::B::C`) is a type in every container form that takes a type.
import A::B::C
import M::T

class X { var n: i32 = 0 }

fn take(v: [unsafe *T::T]) -> usize {
    return v.size()
}

fn make() -> [*T::T?] {
    return [*T::T?]::with_capacity(0)
}

fn ok() -> usize {
    var a                 = [unsafe *T::T]::with_capacity(0)
    var b: [unsafe *T::T]
    var c                 = [*T::T]::with_capacity(0)
    var d                 = [*T::T?]::with_capacity(0)
    var e                 = [unsafe *const T::T]::with_capacity(0)
    var f                 = [unsafe *C::C]::with_capacity(0)
    var g                 = Vector<unsafe *T::T>()
    var h                 = [T::T]::with_capacity(0)
    var n = take([unsafe *T::T]::with_capacity(0)) + make().size()
    return n + a.size() + b.size() + c.size() + d.size() + e.size() + f.size() + g.size() + h.size()
}

fn bad() {
    var p = unsafe *T::T
    var q = *C::C
    var r = &X
    var s = T::T
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/M %t.d/A/B
// RUN: echo 'pub class T { pub var n: i32 = 0 }' > %t.d/M/T.k
// RUN: echo 'pub class C { pub var n: i32 = 0 }' > %t.d/A/B/C.k
// RUN: cp %s %t.d/main.k
// RUN: cd %t.d && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:" --implicit-check-not="Internal Compiler Error"
// CHECK:      main.k:33:21: error [SC094E]: 'T::T' is a type, not a value
// CHECK:      main.k:34:14: error [SC094E]: 'C::C' is a type, not a value
// CHECK:      main.k:35:14: error [SC094E]: 'X' is a type, not a value
// CHECK:      main.k:36:13: error [SC094E]: 'T::T' is a type, not a value
// CHECK-NEXT: fix-it:"{{.*}}":{36:17-36:17}:"()"
