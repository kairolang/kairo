// A skipped imported C++ default that does not fold to a constant has no
// value to pass: SC107E, with a note naming the default.

ffi "c++" import "skip_defs.hh"

fn a() -> i32 {
    return nonconst(b: 1)
}

fn b() -> i32 {
    return text(b: 1)
}

fn c() -> i32 {
    return dep(1, c: 2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: ffi_skip_nonconst.k:7:{{[0-9]+}}: error [SC107E]: parameter 'b' is given but 'a' before it is left to its C++ default
// DIAG: skip_defs.hh:{{[0-9]+}}:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'a' defaults to 'counter()', which is not a constant
// DIAG: ffi_skip_nonconst.k:11:{{[0-9]+}}: error [SC107E]: parameter 'b' is given but 's' before it is left to its C++ default
// DIAG: skip_defs.hh:{{[0-9]+}}:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 's' defaults to '"x"', which is not a constant
// DIAG: ffi_skip_nonconst.k:15:{{[0-9]+}}: error [SC107E]: parameter 'c' is given but 'b' before it is left to its C++ default
// DIAG: skip_defs.hh:{{[0-9]+}}:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'b' defaults to 'sizeof(T)', which is not a constant
