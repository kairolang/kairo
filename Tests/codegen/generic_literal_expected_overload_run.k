// Overloads and the type a literal argument is expected to take. Where the
// candidates disagree at a construction or call argument, writing its type
// arguments chooses (`pick(Box<i64>(7))`; `pick(Box(7))` is ambiguous, as
// `pick(7)` would be at two integer widths); where every candidate expects
// the same type at the argument, that type decides the literal
// (`arity(Box(7))`), as it does with one candidate.

import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> gen(x: T) -> Box<T> { return Box<T>(x) }

fn pick(b: Box<i32>) -> i32 { return 1 }
fn pick(b: Box<i64>) -> i32 { return 2 }

fn arity(b: Box<i64>) -> i32 { return 3 }
fn arity(b: Box<i64>, extra: i32) -> i32 { return 4 }

fn main() -> i32 {
    var l: Box<i64> = Box<i64>(1)
    var s: Box<i32> = Box<i32>(1)
    println(f"{pick(Box<i32>(7))} {pick(Box<i64>(7))} {pick(gen<i32>(7))} {pick(gen<i64>(7))} {pick(l)} {pick(s)}")
    println(f"{arity(Box<i64>(7))} {arity(Box<i64>(7), 1)} {arity(Box(7))} {arity(Box(7), 1)} {arity(gen(7))} {arity(gen(7), 1)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}1 2 1 2 2 1{{$}}
// CHECK-NEXT: {{^}}3 4 3 4 3 4{{$}}
