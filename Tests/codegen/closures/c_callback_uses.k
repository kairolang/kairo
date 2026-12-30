// A function pointer of a C header is a plain `unsafe fn` wherever it stands: a
// table of callbacks, a pointer to one, an out-parameter, a list, a field that
// returns one. A Kairo function defined for C declares its callback with the
// header's typedef or with `unsafe fn`. A C++ function that may throw goes to a
// C callback, and an `ffi "c"` function's pointer is its own address.

ffi "c" import "c_callback_uses.h"
ffi "c++" import "raw_fn_unwind.hh"

import std::io::println

fn tw(x: i32) -> i32 {
    return 2 * x
}

fn ng(x: i32) -> i32 {
    return 0 - x
}

static table: [unsafe fn(i32) -> i32; 2] = [tw, ng]
static pair_: pair                       = pair { a: tw, b: twice_c }
static one:   cbk                        = twice_c
eval   TWO:   cbk                        = tw

ffi "c" fn declared_here(f: cbk) -> i32 {
    return unsafe f(2)
}

ffi "c" fn declared_out(f: unsafe fn(i32) -> i32) -> i32

ffi "c" fn exported(x: i32) -> i32 {
    return x + 1
}

fn inst(f: unsafe fn(i32) -> i32) {
    println(f"installed {unsafe f(3)}")
}

fn getit(n: unsafe *const std::ctypes::c_char) -> unsafe fn(i32) -> i32 {
    return tw
}

fn tables() {
    var s = 0
    for f in table {
        s += apply(f, 2)
    }

    println(f"table {s} {apply(table[0], 2)}")

    var v = make()
    var f = v.tab[1]
    println(
        f"field {unsafe f(4)} {apply(v.tab[0], 3)} {unsafe v.tab[2](5)} {unsafe v.act(6)}",
    )

    v.tab[1] = ng
    var g: unsafe fn(i32) -> i32 = v.tab[1]
    println(f"written {unsafe g(4)}")

    var h = unsafe make_loader().get("x".c_str())
    println(f"getter {unsafe h(2)} {with_getter(getit)}")
}

fn pointers() {
    var p: unsafe *(unsafe fn(i32) -> i32) = ops_ptr()
    var f = unsafe *p
    println(f"pointer {unsafe f(4)} {unsafe p[1](4)}")
    unsafe {
        p[1] = ng
    }

    var q = make().list
    println(f"stored {unsafe q[1](4)} {unsafe g_ops[1](4)}")
    g_ops[0] = ng
    println(f"global {unsafe g_ops[0](4)}")

    var out: unsafe fn(i32) -> i32 = ng
    get_op(unsafe &out)
    println(f"out {unsafe out(4)}")

    var l: [unsafe fn(i32) -> i32; 2] = [tw, ng]
    println(f"list {apply_list(unsafe &l[0], 2, 4)} {apply(l[1], 2)}")
    println(f"pair {apply_pair(unsafe &pair_)} {unsafe one(1)} {unsafe TWO(2)}")
}

fn main() -> i32 {
    tables()
    pointers()
    install(inst)
    install(
        fn (f: unsafe fn(i32) -> i32) {
            println(f"closure {unsafe f(4)}")
        },
    )

    var held: unsafe fn(i32) -> i32 = tw
    println(f"defined {unsafe declared_here(tw)} {unsafe declared_out(held)}")
    println(f"cxx {apply(thrower, 3)} {maybe(&null)}")

    var own: unsafe fn(i32) -> i32 = exported
    println(f"address {echo(exported) == own}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: table 2 4
// CHECK-NEXT: field 8 6 10 12
// CHECK-NEXT: written -4
// CHECK-NEXT: getter 4 10
// CHECK-NEXT: pointer 8 8
// CHECK-NEXT: stored -4 -4
// CHECK-NEXT: global -4
// CHECK-NEXT: out 8
// CHECK-NEXT: list 4 -2
// CHECK-NEXT: pair 6 2 4
// CHECK-NEXT: installed 6
// CHECK-NEXT: closure 8
// CHECK-NEXT: defined 4 6
// CHECK-NEXT: cxx 3 -1
// CHECK-NEXT: address true
