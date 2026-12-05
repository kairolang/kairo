// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A specialization with a different template argument stays a different
// type. When a message quotes two different records of one name, both are
// spelled with their namespaces, so it never reads as a type refused
// against itself.

ffi "c++" import "default_targ_identity.h"

fn main() -> i32 {
    // CHECK: default_targ_identity_errors.k:[[@LINE+2]]:13: error [SC063E]: no matching overload for call to 'take'
    // CHECK-NEXT: note [I900N]: candidate not viable: cannot convert argument of type 'box<i32, other<i32>>' to parameter 'b' of type 'box<i32, def<i32>>'
    var r = take(make_other())

    // CHECK: default_targ_identity_errors.k:[[@LINE+3]]:13: error [SC063E]: no matching overload for call to 'runtime'
    // CHECK-NEXT: note [I900N]: candidate not viable: cannot convert argument of type 'std::basic_string_view<c_char, std::char_traits<c_char>>' to parameter '__arg0' of type 'fmtx::basic_string_view<c_char>'
    var s = cxx::std::basic_string_view<__builtin_c_char>()
    var t = fmtx::runtime(s)

    // CHECK: default_targ_identity_errors.k:[[@LINE+2]]:13: error [SC063E]: no matching overload for call to 'f'
    // CHECK-NEXT: note [I900N]: candidate not viable: cannot convert argument of type 'na::sv<i32>' to parameter '__arg0' of type 'nb::sv<i32>'
    var u = nb::f(nb::g())

    // CHECK: default_targ_identity_errors.k:[[@LINE+1]]:26: error [SC028E]: cannot convert 'na::sv<i32>' to 'nb::sv<i32>'
    var w: nb::sv<i32> = nb::g()

    // CHECK: default_targ_identity_errors.k:[[@LINE+1]]:13: error [SC027E]: no conversion from 'na::sv<i32>' to 'nb::sv<i32>'
    var z = nb::g() as nb::sv<i32>
    return r + t + u
}
