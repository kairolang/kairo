// `w.get()(1)` on a C++ template over U calls the `op ()` of a value only the
// instance types, whether the value is a call's result, a dereference or a
// local; `w.me()(1)` and `w += 1` call the template's own operator, left to the
// instance too; `a + b` on such a value may be derived from its `op +=`. Each
// runs where the operator cannot panic and is refused at the instance where it
// does.

ffi "c++" import "inputs/open_result.h"

struct Bad {
    var c: i32
}

class Own {
    pub fn Own(self) { }
    pub fn op ()(const self, k: i32) panic(Bad) -> i32 {
        panic Bad { c: k }
    }

    pub fn m(const self) panic(Bad) -> i32 {
        panic Bad { c: 0 }
    }

    pub fn op +=(self, k: i32) panic(Bad) {
        panic Bad { c: k }
    }

    pub fn op <<=(self, k: i32) panic(Bad) {
        panic Bad { c: k }
    }
}

class Calm {
    pub var n: i32 = 0
    pub fn Calm(self) { }
    pub fn op ()(const self, k: i32) -> i32 {
        return k
    }

    pub fn m(const self) -> i32 {
        return 6
    }

    pub fn op +=(self, k: i32) {
        self.n += k
    }

    pub fn op <<=(self, k: i32) {
        self.n -= k
    }
}

fn <U> called(const w: Fwd<U>) -> i32 {
    var r = w.get()(1)
    return 1
}

fn <U> local(const w: Fwd<U>) -> i32 {
    var f = w.get()
    f(2)
    return 2
}

fn <U> deref(const w: Fwd<U>) -> i32 {
    (*w.at())(3)
    return 3
}

fn <U> derived(const w: Fwd<U>) -> i32 {
    var r = w.get() + 4
    return 4
}

fn <U> shift(const w: Fwd<U>) -> i32 {
    var v = w.get()
    v <<= 5
    return 5
}

fn <U> compound(@inout w: Fwd<U>) -> i32 {
    w += 1
    return 6
}

fn <U> chained(const w: Fwd<U>) -> i32 {
    var r = w.me()(1)
    return 6
}

fn <U> value(const w: Fwd<U>) -> i32 {
    return w.get()(10) + (*w.at())(20) + (w.get() + 30).n + w.me()(1)
}

fn main() -> i32 {
    var c = Fwd<Calm>(Calm())
    var o = Fwd<Own>(Own())
    var n = called(c) + local(c) + deref(c) + derived(c) + shift(c)
    n += compound(&c) + chained(c) + value(c)
    eval if defined!(CALLED) {
        n += called(o)
    }

    eval if defined!(LOCAL) {
        n += local(o)
    }

    eval if defined!(DEREF) {
        n += deref(o)
    }

    eval if defined!(DERIVED) {
        n += derived(o)
    }

    eval if defined!(SHIFT) {
        n += shift(o)
    }

    eval if defined!(COMPOUND) {
        n += compound(&o)
    }

    eval if defined!(CHAINED) {
        n += chained(o)
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe || test $? -eq 93
// RUN: { %kairo %s -DCALLED -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=called
// RUN: { %kairo %s -DLOCAL -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=local
// RUN: { %kairo %s -DDEREF -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=deref
// RUN: { %kairo %s -DDERIVED -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=derived
// RUN: { %kairo %s -DSHIFT -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=shift
// RUN: { %kairo %s -DCOMPOUND -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=compound
// RUN: { %kairo %s -DCHAINED -o %t.bad.exe 2>&1 || true; } | %FileCheck %s -DFN=chained
// CHECK: error [CL001E]: static assertion failed{{.*}}: this call may panic here, and nothing handles the error
// CHECK: in instantiation of function template specialization '{{.*}}[[FN]]<{{.*}}Own>' requested here
