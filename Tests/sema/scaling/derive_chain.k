// Thousands of classes, each derived from the one before: a constructor
// overrides nothing, so it looks through no base.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py derives 6000 > %t.d/main.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/main.k
