// What stays an error on a callable reached through a C++ reference: the
// ordinary call checks of the referee. A function pointer with the wrong
// argument count or type is judged against its own signature, a function
// object against its operator() set, and an element that is no callable
// names the element's type, not the reference.

ffi "c++" import "vector";
ffi "c++" import "cxx_call_through_ref.h"

fn main() -> i32 {
    var t = fn_table()
    var a = adder_table()
    var n = cxx::std::vector<i64>()
    var p = t[0](1, 2)
    var q = t[0]("x")
    var r = a[0]("x")
    var s = n[0](1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: cxx_call_through_ref_errors.k:14:13: error [SC099E]: 'unsafe fn (i32) -> i32' takes 1 argument(s), 2 given
// CHECK: cxx_call_through_ref_errors.k:15:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK: cxx_call_through_ref_errors.k:16:13: error [SC063E]: no matching overload for call to 'op ()'
// CHECK: cxx_call_through_ref_errors.k:17:13: error [SC062E]: 'i64' is not callable
