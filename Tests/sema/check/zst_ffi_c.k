// A zero-sized value by value across an ffi "c" function or struct is SC369E,
// as for @export; a pointer to one crosses C as any pointer. Its own file: the
// ffi "c" checks run after the type checks, which stop at the errors of
// zst_errors.k.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC369E

struct Marker { }
struct Two { var a: Marker; var b: Marker }

// CHECK: zst_ffi_c.k:[[@LINE+1]]:{{[0-9]+}}: error [SC369E]: parameter 'm' of 'ffi "c"' function 'take_marker' has type 'Marker', which is zero-sized, and C has no zero-sized type both sides agree on
ffi "c" fn take_marker(m: Marker) -> i32

// CHECK: zst_ffi_c.k:[[@LINE+1]]:{{[0-9]+}}: error [SC369E]: 'ffi "c"' function 'give_two' returns 'Two', which is zero-sized
ffi "c" fn give_two() -> Two

// A pointer to a zero-sized type crosses C as any pointer.
ffi "c" fn take_marker_at(m: *Marker) -> i32

ffi "c" struct CMarked {
    // CHECK: zst_ffi_c.k:[[@LINE+1]]:{{[0-9]+}}: error [SC369E]: field 'm' of 'ffi "c"' struct 'CMarked' has type 'Marker', which is zero-sized
    var m: Marker
    var x: i32
}
