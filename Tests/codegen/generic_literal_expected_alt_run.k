// Overloads that disagree at an argument: the call that is the argument is
// tried at each candidate's parameter type, and the one candidate it can be
// is chosen. A literal the guessed type cannot hold (300 at Box<u8>) is no
// match, and a float literal is no match for an integer type.

import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }

fn which(b: Box<i64>) -> i32 { return 1 }
fn which(b: Box<f64>) -> i32 { return 2 }

fn narrow(b: Box<i64>) -> i32 { return 7 }
fn narrow(b: Box<f32>) -> i32 { return 8 }

fn pk(b: Box<u8>) -> i32 { return 3 }
fn pk(b: Box<i64>) -> i32 { return 4 }

class Sink {
    pub fn Sink(self) { }
    pub fn put(self, b: Box<i64>) -> i32 { return 5 }
    pub fn put(self, b: Box<f64>) -> i32 { return 6 }
}

fn main() -> i32 {
    println(f"{which(Box<i64>(1))} {which(Box<f64>(1))} {which(Box<f64>(6.5))} {which(mk<f64>(6.5))}")
    println(f"{which(Box<i64>(1))} {which(Box<f64>(1))} {which(Box(6.5))} {which(mk(6.5))}")
    println(f"{pk(Box<u8>(1))} {pk(Box<i64>(300))} {pk(Box<i64>(300))} {pk(mk<i64>(300))}")
    println(f"{pk(Box<u8>(1))} {pk(Box<i64>(300))} {pk(Box(300))} {pk(mk(300))}")
    println(f"{narrow(Box<i64>(1))} {narrow(Box<f32>(1))} {narrow(Box<f32>(6.5))} {narrow(mk<f32>(6.5))}")
    println(f"{narrow(Box<i64>(1))} {narrow(Box<f32>(1))} {narrow(Box(6.5))} {narrow(mk(6.5))}")
    var s = Sink()
    println(f"{s.put(Box<i64>(1))} {s.put(Box<f64>(1))} {s.put(Box<f64>(6.5))} {s.put(mk<f64>(6.5))}")
    println(f"{s.put(Box<i64>(1))} {s.put(Box<f64>(1))} {s.put(Box(6.5))} {s.put(mk(6.5))}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}1 2 2 2{{$}}
// CHECK-NEXT: {{^}}1 2 2 2{{$}}
// CHECK-NEXT: {{^}}3 4 4 4{{$}}
// CHECK-NEXT: {{^}}3 4 4 4{{$}}
// CHECK-NEXT: {{^}}7 8 8 8{{$}}
// CHECK-NEXT: {{^}}7 8 8 8{{$}}
// CHECK-NEXT: {{^}}5 6 6 6{{$}}
// CHECK-NEXT: {{^}}5 6 6 6{{$}}
