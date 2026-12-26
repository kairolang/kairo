// Incremental Sema: what a file's imports name is looked up anew once per edit.
// The files queued behind the edited one keep their text and take the answers of
// its step: looked up again for each of them, the search directories would be
// read once per file. KAIRO_LIVE_DEBUG prints the counts of a step; that the
// results are a fresh run's is replay_tier_cost.k's to show, over the same edits.

// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/tier_cost %t.d/s
// RUN: cd %t.d && env KAIRO_LIVE_DEBUG=1 %kairo s/main.k -I s -A R058W --threads=2 --incr-replay-in-place --incr-replay-two-tier --incr-replay-overlay --incr-replay=%S/inputs/tier_cost.replay 2>&1 | %FileCheck %s
// CHECK: [live] cost of 1 files: {{.*}} imports 1 in
// CHECK: incr-replay: fg s/base.k: refresh (1 of 50 files, 6 pending)
// CHECK: [live] cost of 6 files: {{.*}} imports 0 in
// CHECK: incr-replay: step 1 core_body: refresh (6 of 50 files, 0 pending)
