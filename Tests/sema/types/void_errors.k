// `void` is a complete type, but a pointer written as a pointer to `void` is
// still opaque: no dereference, no index, no arithmetic. `void` is not a
// panic error type: its one value says nothing about what failed.

fn nothing() { }

fn raises_void() panic -> i32 { panic nothing() }

fn main() -> i32 {
    var x: i32 = 1
    var q: unsafe *void = unsafe (&x as unsafe *void)
    var p: *void = unsafe (q as *void)
    var a = p[1]
    var b = *p
    var c = p + 1
    var d = unsafe q[2]
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: void_errors.k:7:39: error [SC212E]: type 'void' cannot be panicked: 'void' carries no information; an error is a type that says what failed
// CHECK: void_errors.k:13:13: error [SC070E]: cannot index '*void': 'void' has no element to read
// CHECK: void_errors.k:14:13: error [SC070E]: cannot dereference '*void'
// CHECK: void_errors.k:15:13: error [SC067E]: pointer arithmetic moves in units of the pointee, and '*void' points to void; cast it to a typed pointer first
// CHECK: void_errors.k:16:20: error [SC070E]: cannot index 'unsafe *void': 'void' has no element to read
