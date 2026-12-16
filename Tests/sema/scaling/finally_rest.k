// A `finally` after each of thousands of nullables: the rest of the block is
// read once for all of them.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py finally_rest 12000 > %t.d/main.k
// RUN: ulimit -t 40; %kairo --type-check-only %t.d/main.k
