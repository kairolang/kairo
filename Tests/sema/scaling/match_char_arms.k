// A match on a char: its chain of tests is built in one walk of the arms.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py chars 10000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
