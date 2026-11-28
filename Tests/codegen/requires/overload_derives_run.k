// Generic overloads that differ only by a `derives` bound are separate C++
// templates: each function's `derives` bounds are in its emitted template
// head as `__is_base_of(B, T)`, so clang selects among them by the same
// clauses Kairo did: a `derives` bound beside its negation, bounds on two
// unrelated bases, a bound beside no clause, and a negation beside a value
// predicate. The base itself
// satisfies `T derives B`.

import std::io::println

class Base {
    pub fn Base(self) {}
}

class Mid derives Base {
    pub fn Mid(self) {}
}

class Leaf derives Mid {
    pub fn Leaf(self) {}
}

class Other {
    pub fn Other(self) {}
}

// A bound beside its negation.
fn <T> pick(const x: T) -> i32 requires T derives Base {
    return 1
}

fn <T> pick(const x: T) -> i32 requires !(T derives Base) {
    return 2
}

// Bounds on two unrelated bases.
fn <T> kind(const x: T) -> i32 requires T derives Mid {
    return 10
}

fn <T> kind(const x: T) -> i32 requires T derives Other {
    return 20
}

// A bound beside no clause, called where only the second is viable.
fn <T> loose(const x: T) -> i32 requires T derives Mid {
    return 1000
}

fn <T> loose(const x: T) -> i32 {
    return 2000
}

// A negation beside a value predicate.
fn <T> small(const x: T) -> i32 requires !(T derives Base) && sizeof T <= 8 {
    return 100
}

fn main() -> i32 {
    println(f"pick: {pick(Base())} {pick(Mid())} {pick(Leaf())} {pick(Other())} {pick(7)}")
    println(f"kind: {kind(Mid())} {kind(Leaf())} {kind(Other())}")
    println(f"small: {small(3)} {small(Other())}")
    println(f"loose: {loose(3)} {loose(Other())}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      pick: 1 1 1 2 2
// OUT-NEXT: kind: 10 10 20
// OUT-NEXT: small: 100 100
// OUT-NEXT: loose: 2000 2000
