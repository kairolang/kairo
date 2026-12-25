// Incremental Sema: two files pin one module path, and one of them imports it.
// Every import of the module has an edge to each file, so an edit of either
// re-checks the other's importers, and what the module holds twice (R029E) is
// reported at its importers, not in the edited file. Each step prints what a
// fresh run does, in one batch and in slices (Scripts/incr_replay_check.py).

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/shared_pin %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/shared_pin.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/shared_pin %t.e/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/shared_pin.replay --scratch %t.e/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 body: refresh {{.*}} ok
// CHECK: step 2 signature: refresh {{.*}} ok
// CHECK: step 3 signature_back: refresh {{.*}} ok
// CHECK: step 4 defined_twice: refresh {{.*}} ok
// CHECK: step 5 defined_once: refresh {{.*}} ok
