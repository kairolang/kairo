// A literal of a struct with more fields still: every check of a written field
// finds it by name. The limit is processor time, the form that searches every
// field needs a third more than it.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py struct_literal 18000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only %t.d/main.k
