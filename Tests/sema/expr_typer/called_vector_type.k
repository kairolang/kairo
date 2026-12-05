// A list literal whose one element names a type, then called (`[X]()`), is a
// vector type written as a constructor. It is one SC094E at the call naming
// the empty form `[X]::with_capacity(0)`, with that rewrite as the fix-it when
// the parentheses are empty and no fix-it with arguments. The element is not
// reported again with a `()` fix-it. A one-element list of a value, called,
// stays "not callable".
import M::T

class X { var n: i32 = 0 }

fn take(v: [X]) -> usize {
    return v.size()
}

fn ok() -> usize {
    var a = [X]::with_capacity(0)
    var b = [unsafe *T::T]::with_capacity(0)
    var c = [*X?]::with_capacity(0)
    return a.size() + b.size() + c.size() + take([X]::with_capacity(0))
}

fn bad(x: i32) {
    var a = [X]()
    var b = [unsafe *T::T]()
    var c = [*X?]()
    var d = [X](3)
    var e = take([X]())
    var f = [x]()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/M
// RUN: echo 'pub class T { pub var n: i32 = 0 }' > %t.d/M/T.k
// RUN: cp %s %t.d/main.k
// RUN: cd %t.d && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:" --implicit-check-not="Internal Compiler Error"
// CHECK:      main.k:23:13: error [SC094E]: '[X]' is a vector type, not a constructor; an empty vector is '[X]::with_capacity(0)'
// CHECK-NEXT: fix-it:"{{.*}}":{23:16-23:18}:"::with_capacity(0)"
// CHECK:      main.k:24:13: error [SC094E]: '[unsafe *T::T]' is a vector type, not a constructor; an empty vector is '[unsafe *T::T]::with_capacity(0)'
// CHECK-NEXT: fix-it:"{{.*}}":{24:27-24:29}:"::with_capacity(0)"
// CHECK:      main.k:25:13: error [SC094E]: '[*X?]' is a vector type, not a constructor; an empty vector is '[*X?]::with_capacity(0)'
// CHECK-NEXT: fix-it:"{{.*}}":{25:18-25:20}:"::with_capacity(0)"
// CHECK:      main.k:26:13: error [SC094E]: '[X]' is a vector type, not a constructor; an empty vector is '[X]::with_capacity(0)'
// CHECK:      main.k:27:18: error [SC094E]: '[X]' is a vector type, not a constructor; an empty vector is '[X]::with_capacity(0)'
// CHECK-NEXT: fix-it:"{{.*}}":{27:21-27:23}:"::with_capacity(0)"
// CHECK:      main.k:28:13: error [SC062E]: '[i32; 1]' is not callable

// `[i32]()` stops in the parser: a primitive name begins no expression.
// RUN: echo 'fn g() { var v = [i32]() }' > %t.d/prim.k
// RUN: cd %t.d && { %kairo prim.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PRIM --implicit-check-not="error ["
// PRIM: prim.k:1:19: error [S052E]: expected expression, found 'i32'
