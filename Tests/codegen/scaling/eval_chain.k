// Thousands of eval bindings, each read by the next, reach the object file: the
// emission plan looks up what each one reads.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/../../sema/scaling/gen_scaling.py evals 6000 > %t.d/main.k
// RUN: ulimit -t 60; %kairo -c %t.d/main.k -o %t.o
