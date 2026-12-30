// What an operation in a generic body runs may depend on the instance: through
// an argument, the receiver, a step of a path or a conversion. `runs` moves
// once for every call whose instance picks a body that moves it, although the
// promise is written on the generic functions around it.

import std::io::println

var runs = 0

class Quiet {
    pub var v: i32 = 0
    @pure
    pub fn m(const self) -> i32 {
        return 1
    }
}

class Loud {
    pub var v: i32 = 0
    pub fn m(const self) -> i32 {
        runs += 1
        return 2
    }
}

// a base has the generic method and the derived class another overload
class Wide {
    pub var v: i32 = 0
    @pure
    pub fn <U> m(const self, const p: U) -> i32 {
        return 1
    }
}

class Narrow derives Wide {
    pub var w: i32 = 0
    pub fn m(const self, const p: u8) -> i32 {
        runs += 1
        return 2
    }
}

@no_inline
@pure
fn <T> derived_overload(const d: *Narrow, const p: T) -> i32 {
    return d->m(p)
}

// a base has the other overload and the derived class the generic method
class Plain {
    pub var v: i32 = 0
    pub fn m(const self, const p: u8) -> i32 {
        runs += 1
        return 2
    }
}

class Open derives Plain {
    pub var w: i32 = 0
    @pure
    pub fn <U> m(const self, const p: U) -> i32 {
        return 1
    }
}

@no_inline
@pure
fn <T> base_overload(const d: *Open, const p: T) -> i32 {
    return d->m(p)
}

// a conversion picks among constructors
class Made {
    pub var v: i32 = 0
    pub eval fn <U> Made(self, const o: U) { }
    pub fn Made(self, const o: u8) {
        runs += 1
    }
}

@no_inline
@pure
fn <T> converts(const p: T) -> i32 {
    var c = p as Made
    return 1
}

// a specialization has a method of its own where the primary inherits one
class <T> Method derives Quiet {
    pub var w: i32 = 0
}

class <> Method<u8> derives Quiet {
    pub var w: i32 = 0
    pub fn m(const self) -> i32 {
        runs += 1
        return 2
    }
}

@no_inline
@pure
fn <T> receiver(const d: *Method<T>) -> i32 {
    return d->m()
}

// a specialization gives a field another type
class <T> Field {
    pub var w: Quiet = Quiet()
}

class <> Field<u8> {
    pub var w: Loud = Loud()
}

@pure
fn pick(const p: *Quiet) -> i32 {
    return 1
}

fn pick(const p: *Loud) -> i32 {
    runs += 1
    return 2
}

@no_inline
@pure
fn <T> step(const d: *Field<T>) -> i32 {
    return d->w.m()
}

@no_inline
@pure
fn <T> argument(const d: *Field<T>) -> i32 {
    return pick(&d->w)
}

@no_inline
fn call_derived(const d: *Narrow, x: u8) -> i32 {
    return derived_overload(d, x)
}

@no_inline
fn call_base(const d: *Open, x: u8) -> i32 {
    return base_overload(d, x)
}

@no_inline
fn call_converts(x: u8) -> i32 {
    return converts(x)
}

@no_inline
fn call_receiver(const d: *Method<u8>) -> i32 {
    return receiver(d)
}

@no_inline
fn call_step(const d: *Field<u8>) -> i32 {
    return step(d)
}

@no_inline
fn call_argument(const d: *Field<u8>) -> i32 {
    return argument(d)
}

fn show(const what: string, sum: i32) {
    println(f"{what} {runs} {sum}")
    runs = 0
}

fn main() -> i32 {
    var narrow = Narrow()
    var a      = call_derived(&narrow, 1)
    var b      = call_derived(&narrow, 1)
    show("derived", a + b)
    var open = Open()
    a = call_base(&open, 1)
    b = call_base(&open, 1)
    show("base", a + b)
    a = call_converts(1)
    b = call_converts(1)
    show("converts", a + b)
    var method = Method<u8>()
    a = call_receiver(&method)
    b = call_receiver(&method)
    show("receiver", a + b)
    var field = Field<u8>()
    a = call_step(&field)
    b = call_step(&field)
    show("step", a + b)
    a = call_argument(&field)
    b = call_argument(&field)
    show("argument", a + b)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      derived 2 4
// CHECK-NEXT: base 2 4
// CHECK-NEXT: converts 2 2
// CHECK-NEXT: receiver 2 4
// CHECK-NEXT: step 2 4
// CHECK-NEXT: argument 2 4
