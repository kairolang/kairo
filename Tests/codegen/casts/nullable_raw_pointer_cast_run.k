// A safe pointer and a raw one cross through a nullable on the safe side,
// both ways, inside `unsafe` (casting.mdx, Raw pointer cast):
// `*T? as unsafe *T`, `*T? as unsafe *void` and `unsafe *T as *T?`. Null on
// one side is null on the other: a null `*T?` becomes `&null` and `&null`
// becomes a null `*T?`. The operand is read once, also when it is a call,
// and the cast works on a generic `*T?` and through a narrowed one.

import std::io::println

class Node { pub var v: i32 = 10 }

var calls: i32 = 0

fn pick(p: *Node?) -> *Node? {
    calls += 1
    return p
}

fn <T> raw_of(p: *T?) -> unsafe *T {
    return unsafe (p as unsafe *T)
}

fn main() -> i32 {
    var x: i32 = 41
    var n = Node()
    var r = 0

    var *some? = &x
    var none: *i32? = null

    var unsafe *a = unsafe (some as unsafe *i32)
    var unsafe *b = unsafe (none as unsafe *i32)
    var unsafe *v = unsafe (some as unsafe *void)
    var unsafe *w = unsafe (none as unsafe *void)
    if a == unsafe (&x as unsafe *i32) { r += 1 }
    if b == &null { r += 2 }
    if v != &null && w == &null { r += 4 }

    // and back: the raw pointer to the nullable, null to null
    var *back? = unsafe (a as *i32?)
    var *gone? = unsafe (b as *i32?)
    var *vb?   = unsafe (v as *void?)
    if back? && !gone? && vb? { r += 8 }

    // a call operand is evaluated once, null or not
    var unsafe *np = unsafe (pick(&n) as unsafe *Node)
    var unsafe *nq = unsafe (pick(null) as unsafe *Node)
    unsafe { np->v = 20 }
    if calls == 2 && nq == &null && n.v == 20 { r += 16 }

    // generic, and the narrowed form that already compiled
    if raw_of(some) == a && raw_of(none) == &null { r += 32 }
    if some? {
        var unsafe *c = unsafe (some as unsafe *i32)
        unsafe { *c = 42 }
    }

    println(f"x {x} v {n.v} calls {calls}")
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}} [

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %t.exe > %t.out; test $? -eq 63
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT: x 42 v 20 calls 2
