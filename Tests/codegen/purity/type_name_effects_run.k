// The name of a generic type stands for another class in each instance: a
// specialization may have a method or a constant of its own where the primary
// inherits one. `runs` moves once for every call that reaches a body of the
// specialization, although the promise is written on the functions around it.

import std::io::println

var runs = 0

class Base {
    pub var  v:     i32 = 0
    pub eval LIMIT: i32 = 4

    @pure
    pub static fn make() -> i32 {
        return 1
    }
}

class <T> Item derives Base {
    pub var w: i32 = 0
}

class <> Item<u8> {
    pub var  w:     i32 = 0
    pub eval LIMIT: i64 = 4

    pub static fn make() -> i32 {
        runs += 1
        return 2
    }
}

type <T> Same = Item<T>

@pure
fn pick(const p: i32) -> i32 {
    return 1
}

fn pick(const p: i64) -> i32 {
    runs += 1
    return 2
}

@no_inline
@pure
fn <T> by_name(const p: T) -> i32 {
    return Item<T>::make()
}

@no_inline
@pure
fn <T> by_constant(const p: T) -> i32 {
    return pick(Item<T>::LIMIT)
}

@no_inline
@pure
fn <T> by_local_alias(const p: T) -> i32 {
    type Local = Item<T>
    return Local::make()
}

@no_inline
@pure
fn <T> by_generic_alias(const p: T) -> i32 {
    return Same<T>::make()
}

class <T> Derived derives Item<T> {
    pub var z: i32 = 0

    @no_inline
    @pure
    pub fn by_self(const self) -> i32 {
        return Self::make()
    }

    @no_inline
    @pure
    pub fn by_self_constant(const self) -> i32 {
        return pick(Self::LIMIT)
    }
}

class <T> Holder {
    @pure
    pub static fn go() -> i32 {
        return Item<T>::make()
    }
}

@no_inline
@pure
fn by_instance(x: i32) -> i32 {
    return Holder<u8>::go()
}

@no_inline
fn call_name(x: u8) -> i32 {
    return by_name(x)
}

@no_inline
fn call_constant(x: u8) -> i32 {
    return by_constant(x)
}

@no_inline
fn call_local_alias(x: u8) -> i32 {
    return by_local_alias(x)
}

@no_inline
fn call_generic_alias(x: u8) -> i32 {
    return by_generic_alias(x)
}

@no_inline
fn call_self(const d: *Derived<u8>) -> i32 {
    return d->by_self()
}

@no_inline
fn call_self_constant(const d: *Derived<u8>) -> i32 {
    return d->by_self_constant()
}

@no_inline
fn call_instance(x: i32) -> i32 {
    return by_instance(x)
}

fn show(const what: string, sum: i32) {
    println(f"{what} {runs} {sum}")
    runs = 0
}

fn main() -> i32 {
    var a = call_name(1)
    var b = call_name(1)
    show("name", a + b)
    a = call_constant(1)
    b = call_constant(1)
    show("constant", a + b)
    a = call_local_alias(1)
    b = call_local_alias(1)
    show("local alias", a + b)
    a = call_generic_alias(1)
    b = call_generic_alias(1)
    show("generic alias", a + b)
    var d = Derived<u8>()
    a = call_self(&d)
    b = call_self(&d)
    show("self", a + b)
    a = call_self_constant(&d)
    b = call_self_constant(&d)
    show("self constant", a + b)
    a = call_instance(1)
    b = call_instance(1)
    show("instance", a + b)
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
// CHECK:      name 2 4
// CHECK-NEXT: constant 2 4
// CHECK-NEXT: local alias 2 4
// CHECK-NEXT: generic alias 2 4
// CHECK-NEXT: self 2 4
// CHECK-NEXT: self constant 2 4
// CHECK-NEXT: instance 2 4
