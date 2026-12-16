// Thousands of eval bindings, each read by the next: what an item needs is
// looked up, not searched for among every other item's needs.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py evals 4000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
