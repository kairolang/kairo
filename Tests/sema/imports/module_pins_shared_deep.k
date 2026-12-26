// A file that pins its module path two directories below a search directory is
// found by that path (inputs/module_pins_shared_deep), and an -I that reaches it
// a second time finds the same file.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_deep && %kairo main.k --type-check-only
// RUN: cd %S/inputs/module_pins_shared_deep && %kairo main.k -I src/inner --type-check-only
