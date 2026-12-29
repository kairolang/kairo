// Incremental Sema, two tiers: a text that is tried and thrown away while the
// whole graph waits to be checked (replay_whole_due.k). It is tried on the checked
// graph, and gives what a fresh run gives (Scripts/fuzz.py replay)

// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/live %t.d/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/whole_due_aside.replay --scratch %t.d/scratch --expect-aside a_text_tried_while_it_waits=refresh | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 2 a_text_tried_while_it_waits: full (the edited files now use an instance before the kept file that used it first) {{.*}} fg a.k refresh {{.*}} the whole check waits); aside b.k refresh {{.*}} ok
