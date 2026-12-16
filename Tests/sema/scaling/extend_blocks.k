// Thousands of types with an `extend` block each: only blocks of one type
// are compared for a member declared twice.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py extends 24000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
