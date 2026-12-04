// A `derives` bound orders tied generic overloads as an `impl` bound does: a
// clause beats none, and `derives B && X` beats `derives B`. clang picks the
// same overload, because every head spells `T derives B` as one concept, so
// the two `derives Base` conjuncts are one atomic constraint to it.

import std::io::println

interface Shows {
    fn show(self) -> i32
}

class Base {
    pub fn Base(self) {}
}

class Mid derives Base {
    pub fn Mid(self) {}
}

class Full derives Base impl Shows {
    pub fn Full(self) {}

    pub fn show(self) -> i32 {
        return 9
    }
}

// A bound beside no clause.
fn <T> kind(const x: T) -> i32 requires T derives Base {
    return 1
}

fn <T> kind(const x: T) -> i32 {
    return 2
}

// A bound and a conformance beside the bound alone.
fn <T> shown(const x: T) -> i32 requires T derives Base && T impl Shows {
    return 3
}

fn <T> shown(const x: T) -> i32 requires T derives Base {
    return 4
}

// A negated bound beside no clause.
fn <T> neg(const x: T) -> i32 requires !(T derives Base) {
    return 5
}

fn <T> neg(const x: T) -> i32 {
    return 6
}

// An inline bound beside no clause.
fn <T derives Base> tag(const x: T) -> i32 {
    return 7
}

fn <T> tag(const x: T) -> i32 {
    return 8
}

fn main() -> i32 {
    println(f"kind: {kind(Base())} {kind(Mid())} {kind(3)}")
    println(f"shown: {shown(Full())} {shown(Mid())}")
    println(f"neg: {neg(3)} {neg(Mid())}")
    println(f"tag: {tag(Mid())} {tag(3)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      kind: 1 1 2
// OUT-NEXT: shown: 3 4
// OUT-NEXT: neg: 5 6
// OUT-NEXT: tag: 7 8
