// Thousands of methods of one name, each taking its own type: two that differ in
// the first parameter's class are never compared further.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py overloads 8000 > %t.d/main.k
// RUN: timeout 30 %kairo --type-check-only %t.d/main.k
