// REQUIRES: host-x86_64, host-linux
// RUN: { %kairo --print-cg %s || true; } | %FileCheck %s
// With no context a C macro takes its C type, and the backend sees that
// type. `LL1` is a `long long`: its value is cast to `signed long long`,
// while the variable it initializes is an i64, `signed long`. `L1` is a
// `long`, the natural spelling of i64. `DEV_MASK` is 0xFFFFFFFF, an
// `unsigned int` in C, so a u32 (an unsuffixed 0xFFFFFFFF would be i64).
// Beside a plain literal the C macro is typed first: `1 + DEV_MASK!` is u32.
ffi "c++" import "typing_dev.h"

fn main() -> i32 {
    var mct_ll   = LL1!
    var mct_l    = L1!
    var mct_mask = DEV_MASK!
    var mct_sum  = 1 + DEV_MASK!
    return (mct_ll + mct_l) as i32 + (mct_mask - mct_sum) as i32
}

// The dump holds the whole library: start at this file's (fid 0) main,
// past its declaration to its definition.
// CHECK-LABEL: identifier {{.*}}[0:{{[0-9]+}}, {{[0-9]+}}) "main"
// CHECK:       identifier {{.*}}[0:{{[0-9]+}}, {{[0-9]+}}) "main"
// CHECK:      signed {{.*}}"signed"
// CHECK-NEXT: long {{.*}}"long"
// CHECK-NEXT: identifier {{.*}}"mct_ll"
// CHECK-NEXT: equal
// CHECK-NEXT: l_paren
// CHECK-NEXT: static_cast
// CHECK-NEXT: less
// CHECK-NEXT: signed {{.*}}"signed"
// CHECK-NEXT: long {{.*}}"long"
// CHECK-NEXT: long {{.*}}"long"
// CHECK-NEXT: greater
// CHECK-NEXT: l_paren
// CHECK-NEXT: numeric_constant {{.*}}"1"
//
// CHECK:      identifier {{.*}}"mct_l"
// CHECK-NEXT: equal
// CHECK-NEXT: l_paren
// CHECK-NEXT: static_cast
// CHECK-NEXT: less
// CHECK-NEXT: signed {{.*}}"signed"
// CHECK-NEXT: long {{.*}}"long"
// CHECK-NEXT: greater
//
// CHECK:      unsigned {{.*}}"unsigned"
// CHECK-NEXT: int {{.*}}"int"
// CHECK-NEXT: identifier {{.*}}"mct_mask"
// CHECK-NEXT: equal
// CHECK-NEXT: l_paren
// CHECK-NEXT: static_cast
// CHECK-NEXT: less
// CHECK-NEXT: unsigned {{.*}}"unsigned"
// CHECK-NEXT: int {{.*}}"int"
// CHECK-NEXT: greater
// CHECK-NEXT: l_paren
// CHECK-NEXT: numeric_constant {{.*}}"4294967295"
//
// CHECK:      unsigned {{.*}}"unsigned"
// CHECK-NEXT: int {{.*}}"int"
// CHECK-NEXT: identifier {{.*}}"mct_sum"
