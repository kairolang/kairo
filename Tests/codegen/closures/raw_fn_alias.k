// A C function pointer over an integer type Kairo spells another way
// (`unsigned long long` beside u64, `DWORD` beside u32) is the `unsafe fn` of
// that integer: from a call, a field, a global or a named function, and back
// into a parameter, a field and a global. A C function handed back to C keeps
// its own address.

ffi "c++" import "raw_fn_alias.hh"

import std::io::println

fn add_one(v: u64) -> u64 {
    return v + 1
}

@no_inline fn call(f: unsafe fn(u64) -> u64, v: u64) -> u64 {
    unsafe {
        return f(v)
    }
}

fn fetch() -> unsafe fn(u64) -> u64 {
    return get_wide()
}

fn maybe(w: *Wide) -> (unsafe fn(u64) -> u64)? {
    return w->f
}

fn main() -> i32 {
    var w                            = Wide { f: add_one }
    var named: unsafe fn(u64) -> u64 = twice
    var held:  fn(u64) -> u64        = twice
    println(
        f"in: {call(fetch(), 1)} {call(w.f, 2)} {call(named, 3)} {call(global_wide, 4)} {held(5)}",
    )

    w.f = named
    var m? = maybe(&w)
    if m? {
        println(f"maybe: {m(6)}")
    }

    println(
        f"out: {run_wide(add_one, 1)} {run_wide(named, 2)} {run_wide(fn (v: u64) -> u64 { return v + 5 }, 3)}",
    )

    println(
        f"same: {is_twice(twice)} {is_twice(get_wide())} {is_twice(global_wide)}",
    )

    var own: unsafe fn(u64) -> u64 = add_one
    global_wide = own
    println(f"global: {call(global_wide, 7)} {is_twice(global_wide)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/a0 --cache-dir %t.d/c0
// RUN: %t.d/a0 > %t.d/out0
// RUN: %FileCheck %s --match-full-lines < %t.d/out0
// RUN: %kairo %s -O2 -o %t.d/a2 --cache-dir %t.d/c2
// RUN: %t.d/a2 > %t.d/out2
// RUN: %FileCheck %s --match-full-lines < %t.d/out2
// CHECK:      in: 2 3 6 8 10
// CHECK-NEXT: maybe: 12
// CHECK-NEXT: out: 2 4 8
// CHECK-NEXT: same: true true true
// CHECK-NEXT: global: 8 false
