// Incremental Sema: a file that lies at an import's place and pins another path
// is passed over there, and is a file of the graph through its pin. An edit of
// it that keeps the pin is re-checked in place, as any other file's; without
// the pin it answers the first import too. A file deeper down that gains the
// pin joins the module, and leaves it with the pin. Each step prints what a
// fresh run does, from the disk and from buffers
// (Scripts/incr_replay_check.py).

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/passed_over %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=-I --flag=s/other --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/passed_over.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/passed_over %t.e/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=-I --flag=s/other --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/passed_over.replay --scratch %t.e/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 body: refresh {{.*}} ok
// CHECK: step 2 unpinned: full (the file's module path changed) {{.*}} ok
// CHECK: step 3 pinned_again: full {{.*}} ok
// CHECK: step 4 joined: full {{.*}} ok
// CHECK: step 5 joined_twice: {{.*}} ok
// CHECK: step 6 left: full (the file's module path changed) {{.*}} ok
