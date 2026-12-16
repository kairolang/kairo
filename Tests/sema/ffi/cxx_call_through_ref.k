// A C++ subscript is a `T&`. Calling through it calls the referee: an
// element that is a function pointer (`t[0](3)`) or a function object
// (`a[1](5)`), on a mutable and on a `const` container. It is not SC062E
// "'unsafe fn (i32) -> i32&' is not callable".

ffi "c++" import "cxx_call_through_ref.h"

fn main() -> i32 {
    var t = fn_table()          // { add_one, times_two }
    var a = adder_table()       // { Adder{10}, Adder{100} }
    var x = t[0](3)             // 4
    var y = t[1](x)             // 8
    var z = a[1](5)             // 105
    var w = a[0](y)             // 18
    const ct = fn_table()
    const ca = adder_table()
    var u = ct[1](5)            // 10
    var v = ca[0](1)            // 11
    // 4 + 8 + 105 + 18 + 10 + 11 = 156
    return if (x + y + z + w + u + v == 156) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
