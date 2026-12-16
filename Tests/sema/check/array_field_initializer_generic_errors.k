// The checks that keep an unlowered field initializer out of codegen hold
// in a generic record too: an eval array field's initializer is SC116E and
// an initializer that copies an array is SC083E, both reported once at the
// pattern, before any instance is lowered.

class <T impl Default> A {
    eval E: [i32; 2] = [1, 2]
    // DIAG: array_field_initializer_generic_errors.k:[[@LINE-1]]:24: error [SC116E]: an initializer on an eval array-typed field is not yet supported
    pub var a: [T; 2] = if true => [T::make_default(), T::make_default()] else => [T::make_default(), T::make_default()]
    // DIAG: array_field_initializer_generic_errors.k:[[@LINE-1]]:25: error [SC083E]: an array is not copyable
}

fn main() -> i32 {
    var x = A<i32>()
    return x.a[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD
// BUILD-NOT: InterfaceEmitter
// BUILD: error [SC116E]
