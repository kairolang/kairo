// Overloads of a literal in a construction or a generic call, resolved
// by writing the type arguments, and the calls that still infer: one candidate
// takes the literal, or the only parameter type fixes it.

import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> gen(x: T) -> Box<T> { return Box<T>(x) }
fn <T> unbox(b: Box<T>) -> T { return b.v }

fn pick(b: Box<i32>) -> i32 { return 1 }
fn pick(b: Box<i64>) -> i32 { return 2 }

fn one(b: Box<i64>) -> i32 { return 3 }

fn some(b: Box<i32>) -> i32 { return 4 }
fn some(b: Box<string>) -> i32 { return 5 }

class Two {
    pub var n: i32
    pub fn Two(self, b: Box<i32>) { self.n = 6 }
    pub fn Two(self, b: Box<i64>) { self.n = 7 }
    pub fn put(self, b: Box<i32>) -> i32 { return 8 }
    pub fn put(self, b: Box<i64>) -> i32 { return 9 }
}

fn main() -> i32 {
    var x: i32 = 5
    var t = Two(Box<i64>(1))
    println(f"{pick(Box<i32>(7))} {pick(Box<i64>(7))} {pick(gen<i32>(7))} {pick(gen<i64>(7))} {pick(Box(x))}")
    println(f"{Two(Box<i32>(7)).n} {Two(Box<i64>(7)).n} {t.put(Box<i32>(7))} {t.put(Box<i64>(7))}")
    println(f"{one(Box(7))} {one(gen(7))} {some(Box(7))} {some(Box("s"))} {unbox(Box(7))} {unbox(gen(8))}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}1 2 1 2 1{{$}}
// CHECK-NEXT: {{^}}6 7 8 9{{$}}
// CHECK-NEXT: {{^}}3 3 4 5 7 8{{$}}
