// A C++ overload set that no function pointer parameter of the operator's
// candidates picks is still no value: neither `ident` takes a Stream&.

ffi "c++" import "cxx_fn_template_arg_reject.hh"

fn main() -> i32 {
    var s = Stream()
    s << ident
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: cxx_fn_template_arg_reject.k:8:10: error [SC094E]: 'ident' names an overloaded function, not a value; call it
