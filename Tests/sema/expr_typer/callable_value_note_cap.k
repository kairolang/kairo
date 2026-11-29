// A C++ overload set named as a value is SC094E with at most three notes at
// its candidates: the header declares an overload per type, and one note per
// overload would bury the error.

ffi "c++" import "cmath"

fn main() -> i32 {
    var q = cxx::std::abs
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="note ["
// CHECK: callable_value_note_cap.k:8:13: error [SC094E]: 'cxx::std::abs' names an overloaded function, not a value; call it
// CHECK-NEXT: note [{{.*}}]: 'abs' is declared here
// CHECK-NEXT: note [{{.*}}]: 'abs' is declared here
// CHECK-NEXT: note [{{.*}}]: 'abs' is declared here
