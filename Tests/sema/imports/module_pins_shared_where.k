// A `where` group is one function, so two files of one pinned module cannot
// each hold members of it (inputs/module_pins_shared_errors, where_a.k and
// where_b.k): R029E at the import, as for any function defined twice.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo where_main.k --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: where_main.k:1:1: error [R029E]: 'sign' is defined in two files of module 'guarded', which share one namespace
