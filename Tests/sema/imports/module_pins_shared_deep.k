// A file that pins its module path two directories below a search directory is
// not found by that path (inputs/module_pins_shared_deep): the failed import
// names it, and the -I that reaches it resolves the import.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_deep && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: main.k:1:1: error [R011E]: failed to resolve import path 'far::away'
// CHECK: '{{.*}}part.k' pins this module path, but files that pin a path are looked for only in a search directory and its immediate subdirectories; pass '-I {{.*}}inner'
// RUN: cd %S/inputs/module_pins_shared_deep && %kairo main.k -I src/inner --type-check-only
