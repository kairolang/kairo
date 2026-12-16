// A literal of a struct with thousands of fields: a written field finds its
// declaration by name in one lookup.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py struct_literal 7000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
