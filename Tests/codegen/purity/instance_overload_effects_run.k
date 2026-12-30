// Which overload a call in a generic body runs may depend on the instance. The
// functions around it have the effects of the one that runs: `runs` moves once
// for every call that gives 2, whichever body the instance picks. An overload
// in the module of the argument's class takes no part in a call that a file
// without it writes.

import self::inputs::instance_overload::argument
import self::inputs::instance_overload::generic
import std::io::println

var runs = 0

@pure
fn <T> pick(const p: T) -> i32 {
    return 1
}

fn pick(const p: u8) -> i32 {
    runs += 1
    return 2
}

@no_inline
@pure
fn <T> free(const p: T) -> i32 {
    return pick(p)
}

class <T> Case {
    pub var v: i32 = 0

    @pure
    pub fn <U> member(const self, const p: U) -> i32 {
        return 1
    }

    pub fn member(const self, const p: u8) -> i32 {
        runs += 1
        return 2
    }
}

@no_inline
@pure
fn <T> method(const c: *Case<i32>, const p: T) -> i32 {
    return c->member(p)
}

@no_inline
fn free_u8(x: u8) -> i32 {
    return free(x)
}

@no_inline
fn method_u8(const c: *Case<i32>, x: u8) -> i32 {
    return method(c, x)
}

@no_inline
fn far(const t: *argument::Tile) -> i32 {
    return generic::through(*t)
}

fn show(const what: string, a: i32, b: i32, counted: i32) {
    var twos = 0
    if a == 2 {
        twos += 1
    }

    if b == 2 {
        twos += 1
    }

    println(f"{what} {twos == counted}")
    runs = 0
}

fn main() -> i32 {
    var a = free_u8(1)
    var b = free_u8(1)
    show("free", a, b, runs)
    var c = Case<i32>()
    a = method_u8(&c, 1)
    b = method_u8(&c, 1)
    show("method", a, b, runs)
    var t = argument::Tile()
    a = far(&t)
    b = far(&t)
    show("far", a, b, argument::runs)
    println(f"far {a}")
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
// CHECK:      free true
// CHECK-NEXT: method true
// CHECK-NEXT: far true
// CHECK-NEXT: far 1
