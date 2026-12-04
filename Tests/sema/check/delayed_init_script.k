// A script's top-level statements belong to no function body, so a local
// of one of their blocks keeps plain storage and cannot be built by a later
// assignment: declared without an initializer and with no default, it is
// SC179E at its declaration, assigned or not.

if true {
    var b: bool
    b = true
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: delayed_init_script.k:7:5: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
