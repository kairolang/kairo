// Incremental Sema, phase 5: the first `@create` of a program needs a file of
// the builtin library that a graph without one does not load. Re-checking the
// edited file alone would report the names that file declares as undeclared,
// so the step is a full check; the graph has the file from then on.
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/plan %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/create_added.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS

// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 create_added: full {{.*}} fg util.k full {{[0-9]+}} ms (the graph has no allocator for @create); ok
// CHECK: step 2 body_after: refresh {{.*}} ok
// CHECK: step 3 create_removed: {{.*}} ok
// CHECK: 4 steps
