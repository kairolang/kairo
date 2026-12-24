// Incremental Sema, phase 5: a step of the live check costs the files it
// re-checks and their edges, not the graph. The fixture is a small graph in
// layers (inputs/tier_cost: base.k and side.k, three files over them, two over
// those, the entry) with the builtin library's files under it, so a count that
// follows the graph is 49 where the step's own is 1.

// The counts: KAIRO_LIVE_DEBUG prints one line per step, a number and a time
// per phase. The edit of base.k replaces the facts of base.k alone, and the
// queue behind it those of the six files that import it.
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/tier_cost %t.d/s
// RUN: cd %t.d && env KAIRO_LIVE_DEBUG=1 %kairo s/main.k -I s -A R058W --threads=2 --incr-replay-in-place --incr-replay-two-tier --incr-replay-overlay --incr-replay=%S/inputs/tier_cost.replay 2>&1 | %FileCheck %s --check-prefix=COST
// COST: [live] cost of 1 files: {{.*}} facts 1 in
// COST: incr-replay: fg s/base.k: refresh (1 of 49 files, 6 pending)
// COST: [live] cost of 6 files: {{.*}} facts 6 in
// COST: incr-replay: step 1 core_body: refresh (6 of 49 files, 0 pending)
// COST: [live] cost of 1 files: {{.*}} facts 1 in
// COST: incr-replay: step 2 entry_body: refresh (1 of 49 files, 0 pending)

// The results: after every step the diagnostics and the interface dump are a
// fresh run's, byte for byte (Scripts/incr_replay_check.py). What a step keeps
// from the one before it is what these edits change: the import order (an
// import added, removed, swapped, a cycle made and undone, a first @create,
// which imports the allocator), the queue (a second edit while it is half
// done) and the diagnostics (a warning of a file re-checked because of another
// file, errors that come and go with the file they are about unedited).
// RUN: rm -rf %t.o && mkdir -p %t.o/p && cp -r %S/inputs/tier_cost %t.o/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.o/p --entry s/main.k --flag=-I --flag=s --flag=-A --flag=R058W --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/tier_cost.replay --scratch %t.o/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 core_body: refresh (6 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 3 create_added: refresh (2 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 4 core_body_after_create: refresh (6 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 6 imports_swapped: refresh (2 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 7 core_breaks_importers: refresh (6 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 8 other_file_while_broken: refresh (3 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 9 core_fixed: refresh (6 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 10 two_queues: refresh {{.*}} ok
// CHECK: step 11 import_added: full (an import was added or removed) {{.*}} ok
// CHECK: step 16 body_in_the_cycle: refresh (2 of 49 files, 0 pending) {{.*}} ok
// CHECK: step 17 core_body_under_the_cycle: refresh (7 of 49 files, 0 pending) {{.*}} ok
// CHECK: modes: full 6, refresh 14; 20 steps

// The same with an error limit that the broken steps go over: a report the limit
// held back is in the diagnostic engine's memory and in no file's list.
// RUN: rm -rf %t.l && mkdir -p %t.l/p && cp -r %S/inputs/tier_cost %t.l/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.l/p --entry s/main.k --flag=-I --flag=s --flag=-A --flag=R058W --flag=--cmax-errors=1 --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/tier_cost.replay --scratch %t.l/scratch | %FileCheck %s --check-prefix=LIMIT --implicit-check-not=DIFFERS
// LIMIT: modes: full 6, refresh 14; 20 steps
