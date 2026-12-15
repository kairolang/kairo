// A loop after each of thousands of proven nullables: a loop follows only the
// places it may write. The limit is processor time, the quadratic form is only
// a few times slower at this size.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py loops 16000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only %t.d/main.k
