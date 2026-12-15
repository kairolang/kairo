// A chain of calls deeper than the stack: what a function does with its
// parameter is read through the whole chain.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py calls 100000 > %t.d/main.k
// RUN: timeout 60 %kairo --type-check-only %t.d/main.k
