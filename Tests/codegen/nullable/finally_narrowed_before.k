// Run: a nullable checked before a `finally` and never written after it is
// read as its value in the finally body, as in any block: `->` through a
// `*T?`, passing it where a `*T` is expected, `@destroy`, arithmetic on a
// value nullable, a local as well as a parameter, and a `const` parameter.
// The checks before and after the run keep the body's reads typed as the
// value (no error) and lowered to the value accessor.

import std::io::println

static dtors: i32 = 0

class CI {
    pub var n: i32 = 0
    fn bump(self) { self.n += 1 }
    fn op finally(self) { dtors += 1 }
}

fn take(c: *CI) { println(f"take {c->n}") }

fn arrow(ci: *CI?) {
    if ci == &null { return }
    finally { ci->bump() }
    println("arrow body")
}

fn call(ci: *CI?) {
    if ci == &null { return }
    finally { take(ci) }
}

fn destroy(ci: *CI?) {
    if ci == &null { return }
    finally { @destroy ci }
}

fn const_param(const ci: *CI?) {
    if ci == &null { return }
    finally { take(ci) }
}

fn local_value(k: i32?) {
    var v: i32? = k
    if !v? { return }
    finally { println(f"local {v + 1}") }
}

fn main() -> i32 {
    var c = CI()
    arrow(&c)
    println(f"after arrow {c.n}")
    arrow(&null)
    call(&c)
    call(&null)
    const_param(&c)
    var *h = @create CI()
    destroy(h)
    destroy(&null)
    println(f"dtors {dtors}")
    local_value(41)
    local_value(null)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// RUN: { %kairo %s --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: __value()

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT:      arrow body
// OUT-NEXT: after arrow 1
// OUT-NEXT: take 1
// OUT-NEXT: take 1
// OUT-NEXT: dtors 1
// OUT-NEXT: local 42
