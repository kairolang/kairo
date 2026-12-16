// A match names each variant of a large enum: a name is looked up in the
// enum's table.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py variants 16000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
