// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
//
// A pointer to a C integer alias (`unsigned long long *` where u64 is
// `unsigned long`) reaches C++ as the type the header spelled, wherever it
// crosses: an argument of a call through a function-pointer field, a store
// into a field, a field read, a function's result, the address of an alias
// field, and a nested call whose argument the lowering holds in a local.
// typedef_pointee_cross_target.k: a direct call's argument.

ffi "c" import "alias_pointer_positions.h"

fn twice(p: unsafe *u64) -> u64 {
    return unsafe *p * 2
}

fn main() -> i32 {
    var b      = make_box()
    var x: u64 = 1
    unsafe b.fill(unsafe &x, 2) // through a function pointer: x = 3

    b.p = unsafe &x          // a field store
    var r: unsafe *u64 = b.p // a field read
    unsafe { // x = 7
        *r += 4
    }

    var q: unsafe *u64 = get_cell()  // a result: g_cell = 7
    var y: unsafe *u64 = unsafe &b.v // an alias field's address: b.v = 3

    unsafe b.fill(unsafe &b.v, twice(unsafe &b.v)) // b.v = 3 + 6 = 9

    // 7 + 7 + 9 + 19 = 42
    return (x + unsafe *q + unsafe *y + 19) as i32
}

// DIAG-NOT: error
