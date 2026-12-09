// Every call of an `@always_inline` function must be one the compiler can
// inline. Each way one cannot be is SC401E, naming the reason, with a note at
// the attribute and a fix-it that removes it: no body (an `ffi` declaration,
// a declaration nothing defines, an interface requirement), dispatch (a
// virtual method, an override), a body another file cannot see (a `pub`
// function that is not `inline`: the fix-it writes `inline`), a call path
// back to itself (direct or through another function), and a use as a
// value (passed, stored, its address taken).

ffi "c" {
    @always_inline
    fn c_side(n: i32) -> i32
}

@always_inline
fn declared_only(n: i32) -> i32

interface Shape {
    @always_inline
    fn area(const self) -> i32
}

class Base {
    @always_inline
    virtual fn v(self) -> i32 { return 0 }
}

class Derived derives Base {
    @always_inline
    override fn v(self) -> i32 { return 1 }
}

@always_inline
pub fn exported(n: i32) -> i32 { return n + 1 }

@always_inline
fn fact(n: u64) -> u64 {
    if n < 2 { return 1 }
    return n * fact(n - 1)
}

@always_inline
fn ping(n: i32) -> i32 {
    if n <= 0 { return 0 }
    return pong(n - 1)
}

fn pong(n: i32) -> i32 { return ping(n) }

@always_inline
fn inc(n: i32) -> i32 { return n + 1 }

fn apply(f: fn (i32) -> i32, n: i32) -> i32 { return f(n) }

fn main() -> i32 {
    var a = apply(inc, 1)
    var g = inc
    return a + g(1) + exported(0) + (fact(1) as i32) + ping(1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: always_inline_errors.k:12:8: error [SC401E]: '@always_inline' function 'c_side' is an ffi declaration, which has no body to inline
// CHECK-DAG: always_inline_errors.k:16:4: error [SC401E]: '@always_inline' function 'declared_only' has no body to inline
// CHECK-DAG: always_inline_errors.k:20:8: error [SC401E]: '@always_inline' function 'area' is an interface requirement, which has no body to inline
// CHECK-DAG: always_inline_errors.k:25:16: error [SC401E]: '@always_inline' function 'v' is virtual: a call through the base runs whichever override the object has, which cannot be inlined
// CHECK-DAG: always_inline_errors.k:30:17: error [SC401E]: '@always_inline' function 'v' overrides a virtual method: a call through the base reaches it indirectly, which cannot be inlined
// CHECK-DAG: always_inline_errors.k:34:8: error [SC401E]: '@always_inline' function 'exported' can be called from another file, which sees only its declaration: make it 'inline' so its body is part of the module's interface
// CHECK-DAG: always_inline_errors.k:39:16: error [SC401E]: '@always_inline' function 'fact' calls itself: the inlined body would hold the call again
// CHECK-DAG: always_inline_errors.k:45:12: error [SC401E]: '@always_inline' function 'ping' reaches itself through this call: the inlined body would hold the call again
// CHECK-DAG: always_inline_errors.k:56:19: error [SC401E]: '@always_inline' function 'inc' is used as a value: a call through the value cannot be inlined
// CHECK-DAG: always_inline_errors.k:57:13: error [SC401E]: '@always_inline' function 'inc' is used as a value: a call through the value cannot be inlined

// The notes and fix-its: the attribute's own range, removed; `inline`
// written in front of `pub fn`'s `fn`; the call that comes back, for the
// path through `pong`.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// NOTE: always_inline_errors.k:34:8: error [SC401E]
// NOTE-NEXT: fix-it:"{{.*}}always_inline_errors.k":{34:5-34:5}:"inline "
// NOTE-NEXT: always_inline_errors.k:33:1: note [SC401N]: the attribute is here
// NOTE: always_inline_errors.k:39:16: error [SC401E]
// NOTE-NEXT: fix-it:"{{.*}}always_inline_errors.k":{36:1-36:15}:""
// NOTE-NEXT: always_inline_errors.k:36:1: note [SC401N]: the attribute is here
// NOTE: always_inline_errors.k:45:12: error [SC401E]
// NOTE-NEXT: fix-it:"{{.*}}always_inline_errors.k":{42:1-42:15}:""
// NOTE-NEXT: always_inline_errors.k:48:33: note [{{[A-Z0-9]+}}]: 'ping' is called again here
// NOTE-NEXT: always_inline_errors.k:42:1: note [SC401N]: the attribute is here
