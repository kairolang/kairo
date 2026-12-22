// Two files of one pinned module that both define a function of one
// signature define one function twice, in one namespace: R029E at the
// import, with a note at each definition (inputs/module_pins_shared_errors,
// sig_a.k and sig_b.k both define `twice(x: i32)`). An overload across the
// files, `half(i32)` beside `half(f64)`, stands.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo sig_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SIG
// RUN: cd %S/inputs/module_pins_shared_errors && not %kairo sig_main.k --type-check-only > /dev/null 2>&1
// SIG: sig_main.k:1:1: error [R029E]: 'twice' is defined in two files of module 'sig', which share one namespace
// SIG: sig_a.k:3:{{[0-9]+}}: note [R029N]: 'twice' is defined here
// SIG: sig_b.k:3:{{[0-9]+}}: note [R029N]: and here
// SIG-NOT: 'half'
