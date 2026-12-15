// Thousands of `finally` bodies in one function with a `return` after each: an
// exit where nothing was moved does not read again the bodies an earlier one
// read in the same state.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py finally_exits 6000 > %t.d/main.k
// RUN: ulimit -t 60; %kairo --type-check-only %t.d/main.k
