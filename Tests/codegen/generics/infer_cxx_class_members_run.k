// A C++ class template deduced from its constructor's arguments is that instance to the rest
// of the program: its fields and methods have the deduced type. By value and by const T&,
// with a C++ default, through a C++ and a Kairo alias, in a generic body, and a copy of an
// instance. A template with a deduction guide or a constructor template, and a T& whose
// argument has no '&' marker, is deduced by C++.

ffi "c++" import "inputs/infer_cxx_class_members.h"

type <T> Mine = cm::Wrap<T>

fn take(x: cm::Wrap<i64>) -> i64 = x.v
fn <T> inner(x: T) -> T { var w = cm::Wrap(x)  return w.v }

fn main() -> i32 {
    var w = cm::Wrap(5i64)
    var x: i64 = w.v
    if x != 5 || w.v != 5 || w.twice() != 10 || take(w) != 5 { return 1 }
    var t = cm::Two(1i16, 2.5)
    var a: i16 = t.a
    var b: f64 = t.b
    if a != 1 || b != 2.5 { return 2 }
    var d = cm::Def(3)
    var da: i32 = d.a
    if da != 3 || d.d != 4 { return 3 }
    var l = cm::Alias(6i64)
    var lv: i64 = l.v
    var m = Mine(7u8)
    var mv: u8 = m.v
    if lv != 6 || mv != 7 { return 4 }
    if inner(8i64) != 8 || inner(1.5) != 1.5 { return 5 }
    var c = cm::Wrap(w)
    var cv: i64 = c.v
    if cv != 5 { return 6 }
    var g = cm::Guided(1i16)
    var k = cm::Conv(1i16)
    if g.n() != 8 || k.n() != 2 { return 7 }
    var n: i16 = 9
    var r = cm::Ref(&n)
    var rv: i16 = r.get()
    var bare = cm::Ref(n)
    if rv != 9 || bare.get() != 9 { return 8 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
