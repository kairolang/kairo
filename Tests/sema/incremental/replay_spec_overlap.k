// Incremental Sema: two member specializations in files that do not import
// each other overlap (SC333E) after an edit of one of them, or stop
// overlapping after an edit of a third. The report is in a file no step
// edits, and each step prints what a fresh run does, in one batch and in
// slices (Scripts/incr_replay_check.py).

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/spec_overlap %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/spec_overlap.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/spec_overlap %t.e/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/spec_overlap.replay --scratch %t.e/scratch | %FileCheck %s --implicit-check-not=DIFFERS

// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 overlaps: refresh {{.*}} ok
// CHECK: step 2 body_while_overlapping: refresh {{.*}} ok
// CHECK: step 3 resolved: refresh {{.*}} ok
// CHECK: step 4 unresolved: refresh {{.*}} ok
// CHECK: step 5 gone: refresh {{.*}} ok

// The errors each step has, which the comparison does not print.
// RUN: rm -rf %t.f && mkdir -p %t.f && cp -r %S/inputs/spec_overlap %t.f/s
// RUN: cd %t.f && %kairo s/main.k -I s --type-check-only --incr-replay=%S/inputs/spec_overlap.replay --incr-replay-in-place 2>&1 | %FileCheck %s --check-prefix=ERRS
// ERRS: incr-replay: step 0 initial: {{.*}}, 0 errors,
// ERRS: incr-replay: step 1 overlaps: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 2 body_while_overlapping: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 3 resolved: refresh {{.*}}, 0 errors,
// ERRS: incr-replay: step 4 unresolved: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 5 gone: refresh {{.*}}, 0 errors,
