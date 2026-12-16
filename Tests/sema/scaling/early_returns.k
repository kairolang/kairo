// Thousands of locals in one function with a `return` after each: every exit
// looks up what it leaves behind, it does not search the function's locals.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py returns 5000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only %t.d/main.k
