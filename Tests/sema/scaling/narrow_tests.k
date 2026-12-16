// Thousands of nullables tested one after another in one function: the state
// after each test is joined from its two sides in one walk of the facts.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py narrow 4000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
