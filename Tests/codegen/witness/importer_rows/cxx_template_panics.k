// `w.get().m()` on a C++ template over U: nothing types the value before the
// instance, so no handler could be checked for a panic. An error at each
// instance whose m panics, and at no other: with a bound that declares m, with
// none, through a longer chain and a local, read or not.

ffi "c++" import "wrap.h"

struct Bad {
    var c: i32
}

interface Get {
    fn m(const self) panic(Bad) -> i32
}

class Own impl Get {
    pub var n: i32 = 1
    pub fn Own(self) { }
    pub fn m(const self) panic(Bad) -> i32 { panic Bad { c: 7 } }
    pub fn calm(const self) -> i32 { return self.n }
    pub fn me(const self) -> *const Own { return &self }
}

class Calm {
    pub var n: i32 = 2
    pub fn Calm(self) { }
    pub fn m(const self) -> i32 { return self.n }
    pub fn calm(const self) -> i32 { return self.n }
    pub fn me(const self) -> *const Calm { return &self }
}

struct Ext {
    var n: i32
}

extend Ext {
    fn m(const self) panic -> i32 { panic Bad { c: self.n } }
}

// Only one m panics, and the arguments pick it: left to the backend.
class Mixed {
    pub fn Mixed(self) { }
    pub fn m(const self) panic(Bad) -> i32 { panic Bad { c: 7 } }
    pub fn m(const self, k: i32) -> i32 { return k }
}

fn <U> dropped(const w: Wrap<U>) -> i32 {
    w.get().m() // 1
    return 0
}

fn <U> read(const w: Wrap<U>) -> i32 {
    var r = w.get().m() // 2
    return 1
}

fn <U> chain(const w: Wrap<U>) -> i32 {
    w.get().me()->m() // 3
    return 0
}

fn <U> local(const w: Wrap<U>) -> i32 {
    var v = w.get()
    v.m() // 4
    return v.calm()
}

fn <U impl Get> bounded(const w: Wrap<U>) panic(Bad) -> i32 {
    return w.get().m() // 5
}

// U declares a panicking m; the receiver is never a U.
fn <U impl Get, V> other(const u: Wrap<U>, const v: Wrap<V>) -> i32 {
    return v.get().m() + u.get().calm()
}

fn <U impl Get> typed(const w: Wrap<U>) panic(Bad) -> i32 {
    var v: U = w.get()
    return v.m()
}

fn <U> only_calm(const w: Wrap<U>) -> i32 {
    eval if U impl Get {
        return w.get().calm()
    } else {
        return w.get().m()
    }
}

fn main() -> i32 {
    var o = Wrap<Own>(Own())
    var c = Wrap<Calm>(Calm())
    var e = Wrap<Ext>(Ext { n: 3 })
    var n = dropped(c) + read(c) + chain(c) + local(c) + other(o, c) + only_calm(o) + only_calm(c)
    eval if defined!(PANICS) {
        n += dropped(o) + dropped(e) + read(o) + chain(o) + local<Own>(o)
        try { n += bounded(o) } catch { n += 100 }
    }

    eval if defined!(MIXED) {
        n += dropped(Wrap<Mixed>(Mixed()))
    }

    try { n += typed(o) } catch { n += 50 }
    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe || test $? -eq 59
// RUN: { %kairo %s -DPANICS --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: { %kairo %s -DMIXED -o %t.mixed.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MIXED
// CHECK: cxx_template_panics.k:48:5: error [SC221E]: unhandled panic: in 'dropped<Own>' this calls 'm' of 'Own', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:96:14: note [SC221N]: 'dropped<Own>' is instantiated here
// CHECK: cxx_template_panics.k:48:5: error [SC221E]: unhandled panic: in 'dropped<Ext>' this calls 'm' of 'Ext', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:96:27: note [SC221N]: 'dropped<Ext>' is instantiated here
// CHECK: cxx_template_panics.k:53:13: error [SC221E]: unhandled panic: in 'read<Own>' this calls 'm' of 'Own', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:96:40: note [SC221N]: 'read<Own>' is instantiated here
// CHECK: cxx_template_panics.k:58:5: error [SC221E]: unhandled panic: in 'chain<Own>' this calls 'm' of 'Own', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:96:50: note [SC221N]: 'chain<Own>' is instantiated here
// CHECK: cxx_template_panics.k:64:5: error [SC221E]: unhandled panic: in 'local<Own>' this calls 'm' of 'Own', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:96:61: note [SC221N]: 'local<Own>' is instantiated here
// CHECK: cxx_template_panics.k:69:12: error [SC221E]: unhandled panic: in 'bounded<Own>' this calls 'm' of 'Own', which may panic with 'Bad'
// CHECK-NEXT: cxx_template_panics.k:97:20: note [SC221N]: 'bounded<Own>' is instantiated here
// MIXED: error [CL001E]: static assertion failed{{.*}}: this call may panic here, and nothing handles the error
// MIXED: in instantiation of function template specialization '{{.*}}dropped<{{.*}}Mixed>' requested here
