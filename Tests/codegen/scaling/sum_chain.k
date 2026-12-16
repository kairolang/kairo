// A sum of 1600 terms is one flat expression for the backend: a nested form
// opens two brackets a term, and clang stops at 2048 open brackets.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/../../sema/scaling/gen_scaling.py sum 1600 > %t.d/main.k
// RUN: ulimit -t 60; %kairo -c %t.d/main.k -o %t.o
