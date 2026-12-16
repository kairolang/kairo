// Thousands of methods of one name, each taking its own type: two that differ in
// the first parameter's class are never compared further.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py overloads 14000 > %t.d/main.k
// RUN: ulimit -t 40; %kairo --type-check-only %t.d/main.k
