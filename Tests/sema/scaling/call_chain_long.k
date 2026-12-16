// A chain of calls deeper than the stack: what a function does with its
// parameter is read through the whole chain.

// --- lit wiring ---
// REQUIRES: long-tests
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py calls 100000 > %t.d/main.k
// RUN: ulimit -t 240; %kairo --type-check-only %t.d/main.k
