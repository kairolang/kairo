// Incremental Sema, phase 5: the observer on a live check is told when trees it
// was shown are freed (SemaObserver::on_freed). In place, once per step, after
// the files of the step; in slices, once the queue of an edit is empty and not
// before; and for a full check, before its first file.

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/plan %t.d/p/s
// RUN: cd %t.d/p && %kairo s/main.k -I s --threads=2 --incr-replay-in-place --incr-replay-observe --incr-replay=%S/inputs/plan.replay 2>&1 | %FileCheck %s
// CHECK-NOT: trees freed
// CHECK: incr-replay: step 0 initial: full
// CHECK-NOT: trees freed
// CHECK: lowered main.k
// CHECK-NEXT: trees freed
// CHECK-NEXT: incr-replay: step 1 body: refresh (3 of 50 files)
// CHECK: checked geo.k

// RUN: rm -rf %t.e && mkdir -p %t.e && cp -r %S/inputs/tier_cost %t.e/s
// RUN: cd %t.e && %kairo s/main.k -I s -A R058W --threads=2 --incr-replay-in-place --incr-replay-two-tier --incr-replay-overlay --incr-replay-observe --incr-replay=%S/inputs/tier_cost.replay 2>&1 | %FileCheck %s --check-prefix=TIER
// TIER: incr-replay: step 0 initial: full
// TIER-NOT: trees freed
// TIER: incr-replay: fg s/base.k: refresh (1 of 49 files, 6 pending)
// TIER-NOT: trees freed
// TIER: lowered main.k
// TIER-NEXT: trees freed
// TIER-NEXT: incr-replay: step 1 core_body: refresh (6 of 49 files, 0 pending)
// TIER: incr-replay: step 10 two_queues: refresh
// TIER: trees freed
// TIER-NEXT: checked
// TIER: incr-replay: step 11 import_added: full
