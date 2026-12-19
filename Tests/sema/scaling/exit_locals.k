// Tens of thousands of locals in one function with a `return` after each:
// an exit visits the locals the state names, and each other local once.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py exits 50000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only %t.d/main.k
