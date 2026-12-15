// A loop after each of thousands of proven nullables: a loop follows only the
// places it may write.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py loops 12000 > %t.d/main.k
// RUN: timeout 20 %kairo --type-check-only %t.d/main.k
