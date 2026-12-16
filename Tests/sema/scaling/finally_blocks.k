// A function with a `finally` after each of its nullables: what the rest of the
// block may do to a place is read from that place's own facts.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py finallys 3000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only %t.d/main.k
