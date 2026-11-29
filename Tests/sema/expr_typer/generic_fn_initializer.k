// A generic function named without its generic arguments is not a value:
// it is a value only as one instance (`two<i32>`). As the initializer of a
// variable with no written type it is SC094E at the initializer, with a note
// at the function, under --type-check-only and in a build alike; the
// variable never reaches code generation untyped. An overload set or a
// method is the same error, with a note at each candidate.

fn <T> two(x: T, y: T) -> i32 { return 0 }
fn ov(v: i32) -> i32 { return v }
fn ov(v: f64) -> f64 { return v }

var global_g = two

fn main() -> i32 {
    var g = two
    var p = (two)
    var o = ov
    var ok = two<i32>
    var s = S()
    var m = s.method
    return ok(1, 2)
}

class S {
    fn method(self) -> i32 { return 1 }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not=CL001E --implicit-check-not=I011W --implicit-check-not=I003E
// CHECK: generic_fn_initializer.k:12:16: error [SC094E]: 'two' is a generic function; it is a value only as one instance, with every generic argument written
// CHECK-NEXT: generic_fn_initializer.k:8:8: note {{.*}}'two' is declared here with 1 generic parameter; write its arguments, as in 'two<...>'
// CHECK-NEXT: generic_fn_initializer.k:15:13: error [SC094E]: 'two' is a generic function; it is a value only as one instance, with every generic argument written
// CHECK-NEXT: generic_fn_initializer.k:8:8: note {{.*}}'two' is declared here with 1 generic parameter; write its arguments, as in 'two<...>'
// CHECK-NEXT: generic_fn_initializer.k:16:14: error [SC094E]: 'two' is a generic function; it is a value only as one instance, with every generic argument written
// CHECK-NEXT: generic_fn_initializer.k:8:8: note {{.*}}'two' is declared here with 1 generic parameter; write its arguments, as in 'two<...>'
// CHECK-NEXT: generic_fn_initializer.k:17:13: error [SC094E]: 'ov' names an overloaded function, not a value; call it
// CHECK-NEXT: generic_fn_initializer.k:9:4: note {{.*}}'ov' is declared here
// CHECK-NEXT: generic_fn_initializer.k:10:4: note {{.*}}'ov' is declared here
// CHECK-NEXT: generic_fn_initializer.k:20:13: error [SC094E]: 's.method' is a function, not a value here; call it
// CHECK-NEXT: generic_fn_initializer.k:25:8: note {{.*}}'method' is declared here
// BUILD: error [SC094E]: 'two' is a generic function
