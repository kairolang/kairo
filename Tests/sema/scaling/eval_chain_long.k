// Tens of thousands of lowercase eval bindings, each read by the next: whether
// one reads itself back is one component lookup, and each naming finding's
// fix-its look only at the tokens spelled like it.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py evals 40000 > %t.d/main.k
// RUN: ulimit -t 30; %kairo --type-check-only -W SC388 %t.d/main.k > /dev/null 2>&1
