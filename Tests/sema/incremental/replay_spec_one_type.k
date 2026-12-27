// Incremental Sema: two member specializations in files that do not import
// each other fix `usize` and `u64`, one type for the target (R052E), after an
// edit of one of them, at one level and with one wider than the other, or
// stop after the next. Each step prints what a fresh run does, in one batch
// and in slices (Scripts/incr_replay_check.py)
// REQUIRES: host-linux || sysroot-x86_64-linux-gnu

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/spec_one_type %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--target=x86_64-unknown-linux-gnu --flag=--incr-replay-in-place --script %S/inputs/spec_one_type.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/spec_one_type %t.e/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--target=x86_64-unknown-linux-gnu --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/spec_one_type.replay --scratch %t.e/scratch | %FileCheck %s --implicit-check-not=DIFFERS

// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 same_level: refresh {{.*}} ok
// CHECK: step 2 same_level_gone: refresh {{.*}} ok
// CHECK: step 3 wider: refresh {{.*}} ok
// CHECK: step 4 body_while_reported: refresh {{.*}} ok
// CHECK: step 5 wider_equal_type: refresh {{.*}} ok
// CHECK: step 6 wider_again: refresh {{.*}} ok
// CHECK: step 7 gone: refresh {{.*}} ok

// The errors each step has, which the comparison does not print
// RUN: rm -rf %t.f && mkdir -p %t.f && cp -r %S/inputs/spec_one_type %t.f/s
// RUN: cd %t.f && %kairo s/main.k -I s --type-check-only --target=x86_64-unknown-linux-gnu --incr-replay=%S/inputs/spec_one_type.replay --incr-replay-in-place 2>&1 | %FileCheck %s --check-prefix=ERRS
// ERRS: incr-replay: step 0 initial: {{.*}}, 0 errors,
// ERRS: incr-replay: step 1 same_level: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 2 same_level_gone: refresh {{.*}}, 0 errors,
// ERRS: incr-replay: step 3 wider: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 4 body_while_reported: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 5 wider_equal_type: refresh {{.*}}, 0 errors,
// ERRS: incr-replay: step 6 wider_again: refresh {{.*}}, 1 errors,
// ERRS: incr-replay: step 7 gone: refresh {{.*}}, 0 errors,
