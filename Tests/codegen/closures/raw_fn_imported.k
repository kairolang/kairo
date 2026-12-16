// An imported C or C++ function pointer is a Kairo `unsafe fn` wherever one is
// wanted: a call's result, a field, a global, the address of a field, a
// nullable, a named function. One goes back into a `noexcept` C++ pointer
// too: a parameter, a field, a global. The -O2 build calls each through the
// pointer as a plain call.

ffi "c++" import "raw_fn_imported.hh"

import std::io::println

fn negate(v: i32) -> i32 {
    return 0 - v
}

@no_inline fn call(f: unsafe fn(i32), v: i32) -> i32 {
    unsafe {
        f(v)
    }

    return last
}

fn fetch() -> unsafe fn(i32) {
    return get_handler()
}

fn maybe(h: *Holder) -> (unsafe fn(i32))? {
    return h->h
}

fn place(h: *Holder) -> *unsafe fn(i32) {
    return &h->h
}

struct Table { pub var f: unsafe fn(i32) }

fn main() -> i32 {
    var h                      = Holder { h: on }
    var direct: unsafe fn(i32) = on
    var field:  unsafe fn(i32) = h.h
    var t                      = Table { f: h.h }
    println(
        f"in: {call(fetch(), 1)} {call(direct, 2)} {call(field, 3)} {call(global_handler, 4)} {call(t.f, 5)} {call(*place(&h), 6)}",
    )

    var m? = maybe(&h)
    if m? {
        println(f"maybe: {call(m, 7)}")
    }

    var q                           = Quiet { f: negate }
    var loud: unsafe fn(i32) -> i32 = q.f
    unsafe {
        println(
            f"quiet: {run_quiet(negate, 1)} {run_quiet(loud, 2)} {loud(3)} {q.f(4)}",
        )
    }

    global_quiet = loud
    println(f"global: {call_global_quiet(5)}")
    global_quiet = negate
    println(f"global: {call_global_quiet(6)}")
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
// CHECK:      in: 1 2 3 4 5 6
// CHECK-NEXT: maybe: 7
// CHECK-NEXT: quiet: -1 -2 -3 -4
// CHECK-NEXT: global: -5
// CHECK-NEXT: global: -6
