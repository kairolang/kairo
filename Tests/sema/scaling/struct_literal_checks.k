// A literal of a struct with more fields still: every check of a written field
// finds it by name.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py struct_literal 18000 > %t.d/main.k
// RUN: timeout 25 %kairo --type-check-only %t.d/main.k
