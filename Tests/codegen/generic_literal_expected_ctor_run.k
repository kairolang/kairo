// A constructor of a class with its list written, or of a class that is not
// generic, types an argument that is a construction or a call at the
// parameter's type, as a function does; where its overloads disagree at that
// argument, the one they can all be tried at is chosen.

import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }

class Lone {
    pub var n: i32
    pub fn Lone(self, b: Box<i64>) { self.n = 1 }
}

class Pick {
    pub var n: i32
    pub fn Pick(self, b: Box<i64>) { self.n = 2 }
    pub fn Pick(self, b: Box<string>) { self.n = 3 }
}

class Narrow {
    pub var n: i32
    pub fn Narrow(self, b: Box<f32>) { self.n = 4 }
    pub fn Narrow(self, b: Box<string>) { self.n = 5 }
}

class <T> Hold {
    pub var n: i32
    pub fn Hold(self, b: Box<i64>, t: T) { self.n = 6 }
    pub fn Hold(self, b: Box<string>, t: T) { self.n = 7 }
}

class Sink {
    pub fn Sink(self) { }
    pub fn put(self, x: i32, b: Box<u8>) -> i32 { return 8 }
    pub fn put(self, x: i32, b: Box<string>) -> i32 { return 9 }
}

fn main() -> i32 {
    var a = Lone(Box<i64>(7)).n
    var b = Lone(Box(7)).n
    var c = Lone(mk(7)).n
    println(f"{a} {b} {c}")

    var d = Pick(Box<i64>(7)).n
    var e = Pick(Box<string>("s")).n
    var f = Pick(Box(7)).n
    var g = Pick(Box("s")).n
    var h = Pick(mk(7)).n
    var i = Pick(mk("s")).n
    println(f"{d} {e} {f} {g} {h} {i}")

    var j = Narrow(Box<f32>(6.5)).n
    var k = Narrow(Box(6.5)).n
    var l = Narrow(Box("s")).n
    println(f"{j} {k} {l}")

    var m = Hold<f64>(Box<i64>(7), 1.5).n
    var o = Hold<f64>(Box(7), 1.5).n
    var p = Hold<f64>(Box("s"), 1.5).n
    var q = Hold(Box(7), 1.5).n
    var r = Hold(Box("s"), 1.5).n
    println(f"{m} {o} {p} {q} {r}")

    var s = Sink()
    var t = s.put(1, Box<u8>(7))
    var u = s.put(1, Box(200))
    var v = s.put(1, Box("s"))
    var w = s.put(1, mk(200))
    println(f"{t} {u} {v} {w}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}1 1 1{{$}}
// CHECK-NEXT: {{^}}2 3 2 3 2 3{{$}}
// CHECK-NEXT: {{^}}4 4 5{{$}}
// CHECK-NEXT: {{^}}6 6 7 6 7{{$}}
// CHECK-NEXT: {{^}}8 8 9 8{{$}}
