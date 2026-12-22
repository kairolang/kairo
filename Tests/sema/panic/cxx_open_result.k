// A C++ function declared `auto` returns whatever its body does: where the body
// returns a call of a Kairo function that panics, the result is an error no
// handler was checked for. It is refused at the instance that panics, for a
// member, a static, a free function and an operator, read or not, and at a call
// outside a generic body; an instance that cannot panic is unchanged.

ffi "c++" import "inputs/open_result.h"

struct Bad {
    var c: i32
}

class Own {
    pub fn Own(self) { }
    pub fn m(const self) panic(Bad) -> i32 {
        panic Bad { c: 7 }
    }
}

class Calm {
    pub fn Calm(self) { }
    pub fn m(const self) -> i32 {
        return 1
    }
}

fn <U> member(const w: Fwd<U>) -> i32 {
    w.call_m()
    return 1
}

fn <U> exact(const w: Fwd<U>) -> i32 {
    var r = w.exact_m()
    return 1
}

fn <U> static_member(const w: Fwd<U>) -> i32 {
    Fwd<U>::static_m(w.v)
    return 1
}

fn <U> free_function(const w: Fwd<U>) -> i32 {
    free_m(w)
    return 1
}

fn <U> plus(const w: Fwd<U>) -> i32 {
    var r = w + 1
    return 1
}

fn <U> minus(const w: Fwd<U>) -> i32 {
    var r = -w
    return 1
}

fn <U> callable(const w: Fwd<U>) -> i32 {
    w(1)
    return 1
}

fn <U> value(const w: Fwd<U>) -> i32 {
    return w.call_m()
}

fn main() -> i32 {
    var c = Fwd<Calm>(Calm())
    var o = Fwd<Own>(Own())
    var n = member(c) + exact(c) + static_member(c) + free_function(c)
    n += plus(c) + minus(c) + callable(c)
    n += value(c)
    c.call_m()
    eval if defined!(MEMBER) {
        n += member(o)
    }

    eval if defined!(EXACT) {
        n += exact(o)
    }

    eval if defined!(STATIC) {
        n += static_member(o)
    }

    eval if defined!(FREE) {
        n += free_function(o)
    }

    eval if defined!(PLUS) {
        n += plus(o)
    }

    eval if defined!(MINUS) {
        n += minus(o)
    }

    eval if defined!(CALLABLE) {
        n += callable(o)
    }

    eval if defined!(CONCRETE) {
        o.call_m()
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s -DMEMBER -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=member
// RUN: { %kairo %s -DEXACT -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=exact
// RUN: { %kairo %s -DSTATIC -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=static_member
// RUN: { %kairo %s -DFREE -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=free_function
// RUN: { %kairo %s -DPLUS -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=plus
// RUN: { %kairo %s -DMINUS -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=minus
// RUN: { %kairo %s -DCALLABLE -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INST -DFN=callable
// RUN: { %kairo %s -DCONCRETE -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.exe || test $? -eq 8
// QUIET-NOT: I011W
// BAD: error [CL001E]: static assertion failed{{.*}}: this call may panic here, and nothing handles the error
// INST: in instantiation of function template specialization '{{.*}}[[FN]]<{{.*}}Own>' requested here
