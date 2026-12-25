// Incremental Sema: a re-check in slices asks the build's specialized methods
// for an overlap (SC333E) once per edit, when its queue is empty, and not once
// per slice. An edit of the entry has no queue, so its count is one pass; an
// edit of the class leaves four files queued and costs one pass in all.

// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/spec_overlap %t.d/s
// RUN: cd %t.d && env KAIRO_LIVE_DEBUG=1 %kairo s/main.k -I s --threads=2 --incr-replay-in-place --incr-replay-two-tier --incr-replay-overlay --incr-replay=%S/inputs/spec_overlap_cost.replay 2>&1 | %FileCheck %s
// CHECK: [live] cost of 1 files: {{.*}} overlaps [[#METHODS:]] in
// CHECK: incr-replay: step 1 entry_body: refresh
// CHECK: [live] cost of 1 files: {{.*}} overlaps 0 in
// CHECK: incr-replay: fg s/lib.k: refresh ({{.*}} 4 pending)
// CHECK: [live] cost of 4 files: {{.*}} overlaps [[#METHODS]] in
// CHECK: incr-replay: step 2 class_body: refresh
