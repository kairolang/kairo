// Thousands of functions, each calling the next, the last with a side effect:
// a body is judged again only when a function it calls turned out impure.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/../../sema/scaling/gen_scaling.py calls 12000 > %t.d/main.k
// RUN: ulimit -t 40; %kairo -c %t.d/main.k -o %t.o
