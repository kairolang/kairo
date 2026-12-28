// The return and the parameters of an override are held to the method of the
// instance its base is, not of the template: a type nested in the base is the
// instance's own (`Sink<f64>::Mode`), a `typename` type is the type it names,
// and a `*T` or a `usize` is C++'s pointer or integer.

ffi "c++" import "override_template_types.h"

import std::io::println

class <T> Sink {
    pub enum Mode { A, B }

    pub struct Row {
        pub var v: T
    }

    pub virtual fn mode(self, x: T) -> Self::Mode {
        return Self::Mode::A
    }

    pub virtual fn row(self, x: T) -> Self::Row {
        return Self::Row { v: x }
    }

    pub virtual fn near(self, x: T) -> *Self::Row? {
        return null
    }

    pub virtual fn keep(self, r: Self::Row, m: Self::Mode) -> i32 {
        return 1
    }
}

class First derives Sink<f64> {
    pub override fn mode(self, x: f64) -> Sink<f64>::Mode {
        return Sink<f64>::Mode::B
    }

    pub fn row(self, x: f64) -> Self::Row {
        return Sink<f64>::Row { v: 5.0 }
    }

    pub fn near(self, x: f64) -> *Sink<f64>::Row? {
        return null
    }

    pub override fn keep(self, r: Sink<f64>::Row, m: Self::Mode) -> i32 {
        return 2
    }
}

class Second derives Sink<i32>, Sink<f64> {
    pub fn mode(self, x: f64) -> Sink<f64>::Mode {
        return Sink<f64>::Mode::B
    }

    pub fn row(self, x: f64) -> Sink<f64>::Row {
        return Sink<f64>::Row { v: 6.0 }
    }

    pub override fn keep(self, r: Sink<f64>::Row, m: Sink<f64>::Mode) -> i32 {
        return 3
    }
}

class Left derives Sink<i32> { }

class Third derives Left, Sink<f64> {
    pub fn mode(self, x: f64) -> Sink<f64>::Mode {
        return Sink<f64>::Mode::B
    }

    pub fn row(self, x: f64) -> Sink<f64>::Row {
        return Sink<f64>::Row { v: 7.0 }
    }
}

class <T> Open derives Sink<T> {
    pub override fn keep(self, r: Sink<T>::Row, m: Self::Mode) -> i32 {
        return 4
    }
}

fn ask_keep(p: *Sink<f64>) -> i32 {
    return p->keep(Sink<f64>::Row { v: 1.0 }, Sink<f64>::Mode::A)
}

fn ask(p: *Sink<f64>) -> string {
    return f"{p->mode(1.0) == Sink<f64>::Mode::B} {p->row(1.0).v}"
}

class CxxFirst derives Plain<f64> {
    var n: i32 = 3

    pub override fn mode(self, x: f64) -> Plain<f64>::Mode {
        return Plain<f64>::Mode::B
    }

    pub override fn row(self, x: f64) -> Plain<f64>::Row {
        return Plain<f64>::Row { v: 5.0 }
    }

    pub override fn get(self, x: f64) -> f64 {
        return 6.0
    }

    pub override fn put(self, x: f64) -> i32 {
        return 7
    }

    pub override fn raw(self, x: f64) -> *i32 {
        return &self.n
    }

    pub override fn count(self, x: f64) -> usize {
        return 8
    }

    pub override fn other(self, x: f64) -> Other<f64>::Mode {
        return Other<f64>::Mode::B
    }
}

class CxxSecond derives Plain<i32>, Plain<f64> {
    var n: i32 = 4

    pub fn mode(self, x: f64) -> Plain<f64>::Mode {
        return Plain<f64>::Mode::B
    }

    pub fn row(self, x: f64) -> Plain<f64>::Row {
        return Plain<f64>::Row { v: 6.0 }
    }

    pub fn get(self, x: f64) -> f64 {
        return 7.0
    }

    pub override fn put(self, x: f64) -> i32 {
        return 8
    }

    pub fn raw(self, x: f64) -> *i32 {
        return &self.n
    }

    pub fn count(self, x: f64) -> usize {
        return 9
    }
}

fn give(x: unsafe *i32) -> i32 {
    return 11
}

class CxxCall derives Plain<i32> {
    pub override fn call(self, x: i32) -> unsafe fn(unsafe *i32) -> i32 {
        return give
    }
}

class CxxRef derives Buffer<i32, 4> {
    var n: i32 = 3

    pub override fn at(self, x: i32) -> ffi::ref<i32> {
        return self.n
    }

    pub override fn raw(self, x: i32) -> *i32 {
        return &self.n
    }
}

class CxxItem derives Buffer<*i32, 4> {
    var p: *i32

    fn CxxItem(self, p: *i32) {
        self.p = p
    }

    pub override fn item(self, x: *i32) -> ffi::ref<*i32> {
        return self.p
    }
}

// The arguments are open: clang judges each instance.
class <T> CxxOpen derives Plain<T> {
    var n: i32 = 6

    pub override fn fixed(self, x: T) -> i32 {
        return 5
    }

    pub override fn raw(self, x: T) -> *i32 {
        return &self.n
    }

    pub override fn count(self, x: T) -> usize {
        return 7
    }
}

class TtClosed derives Closed {
    pub fn put(self, x: i32) -> i32 {
        return 9
    }
}

class <T> TtOpen derives Opened<T> {
    pub fn put(self, x: T) -> i32 {
        return 10
    }
}

fn main() {
    var first  = First()
    var second = Second()
    var third  = Third()
    println(f"{ask(&first)}, {ask(&second)}, {ask(&third)}")
    // CHECK: {{^}}true 5, true 6, true 7{{$}}
    var kept = Open<f64>()
    println(
        f"{ask_keep(&first)} {ask_keep(&second)} {ask_keep(&third)} {ask_keep(&kept)}",
    )

    // CHECK-NEXT: {{^}}2 3 1 4{{$}}
    var cf = CxxFirst()
    var cs = CxxSecond()
    println(f"{ask_double(unsafe &cf)} {ask_more(unsafe &cf)}")
    // CHECK-NEXT: {{^}}256 7382{{$}}
    println(f"{ask_double(unsafe &cs)} {ask_more(unsafe &cs)}")
    // CHECK-NEXT: {{^}}267 8491{{$}}
    var cc   = CxxCall()
    var open = CxxOpen<i32>()
    println(f"{ask_fn(unsafe &cc)} {ask_int(unsafe &open)}")
    // CHECK-NEXT: {{^}}11 567{{$}}
    var n: i32 = 12
    var cr     = CxxRef()
    var ci     = CxxItem(&n)
    println(f"{ask_buffer(unsafe &cr)} {ci.pointee()}")
    // CHECK-NEXT: {{^}}33 12{{$}}
    var tc = TtClosed()
    var to = TtOpen<i32>()
    println(f"{ask_tt(unsafe &tc)} {ask_tt(unsafe &to)}")
    // CHECK-NEXT: {{^}}9 10{{$}}
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
