// Incremental Sema: an edit adds a file's first extension of a class that
// another file declares. That file does not import the edited one, and the note
// on its error names the extension, so the edit is a full check. Once the
// extension is there, an edit of it re-checks the class's file too. Each step
// prints what a fresh run does, in one batch and in slices
// (Scripts/incr_replay_check.py).

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/extension_added %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/extension_added.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/extension_added %t.e/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/extension_added.replay --scratch %t.e/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 extension_added: full (the edit extends a record of a file outside its refresh set) {{.*}} ok
// CHECK: step 2 body_after: refresh {{.*}} ok
// CHECK: step 3 extension_removed: refresh {{.*}} ok
