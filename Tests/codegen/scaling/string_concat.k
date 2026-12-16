// A string built from hundreds of lines in one expression: its tokens share one
// anchor, and a walk for a free byte crosses the taken ones once, not per token.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/../../sema/scaling/gen_scaling.py concat 800 > %t.d/main.k
// RUN: ulimit -t 90; %kairo -c %t.d/main.k -o %t.o
