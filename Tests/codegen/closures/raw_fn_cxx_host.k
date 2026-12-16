// C++ sees a Kairo `unsafe fn` as the plain `R (*)(A)`, never `noexcept`:
// a C++ file passes an ordinary function and a captureless lambda to a
// parameter, stores one in a field, inside another type too, and takes a
// result, through `#include "*.k"` and through the emitted header alike. Both
// sides mangle the pointer type, so the link is the check that they agree.

pub struct Hooks { pub var on_value: unsafe fn(i32) -> i32 }

pub class <T> Slot {
    pub var v: T
    pub fn Slot(self, v: T) {
        self.v = v
    }

    pub fn get(const self) -> T {
        return self.v
    }
}

pub fn apply(f: unsafe fn(i32) -> i32, x: i32) -> i32 {
    unsafe {
        return f(x)
    }
}

pub fn run(h: *Hooks, x: i32) -> i32 {
    unsafe {
        return h->on_value(x)
    }
}

pub fn unwrap_slot(s: *Slot<unsafe fn(i32) -> i32>, x: i32) -> i32 {
    return apply(s->get(), x)
}

pub fn pick() -> unsafe fn(i32) -> i32 {
    return triple
}

pub fn triple(x: i32) -> i32 {
    return x * 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/raw_fn_cxx_host.hh
// HDR-DAG: ::__kairo_raw_fn<signed int(signed int)> on_value
// HDR-DAG: signed int apply({{ ?}}::__kairo_raw_fn<signed int(signed int)> f, signed int x) noexcept;
// HDR-DAG: ::__kairo_raw_fn<signed int(signed int)> pick() noexcept;
// RUN: cd %S && %kcc -c raw_fn_cxx_host.k -o %t.d/lib.o
// RUN: cd %S && %kcc -c raw_fn_cxx_host.cc -o %t.d/host.o
// RUN: %kcc %t.d/host.o %t.d/lib.o -o %t.d/app && %t.d/app; test $? -eq 42
// RUN: %clangxx -std=c++23 -DUSE_HEADER -I %t.d/h -I %S/../../../Lib -c %S/raw_fn_cxx_host.cc -o %t.d/hosth.o
// RUN: %kcc %t.d/hosth.o %t.d/lib.o -o %t.d/apph && %t.d/apph; test $? -eq 42
// RUN: cd %S && %kcc -O2 -c raw_fn_cxx_host.k -o %t.d/lib2.o
// RUN: cd %S && %kcc -O2 -c raw_fn_cxx_host.cc -o %t.d/host2.o
// RUN: %kcc %t.d/host2.o %t.d/lib2.o -o %t.d/app2 && %t.d/app2; test $? -eq 42
