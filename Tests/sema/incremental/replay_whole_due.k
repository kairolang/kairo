// Incremental Sema, two tiers: an edit after which the whole graph has to be
// checked, for a reason that is known only once the edited file is. That file is
// reported first (`fg`), and what the whole check prints is what a fresh run does
// (Scripts/fuzz.py replay)

// An instance's first use moves. Another edit does not start from that state: it
// is the whole check at once
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/live %t.d/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/whole_due.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 a_stops_naming_it: full (an instance the edited files used first is now used first by a kept file) {{.*}} fg a.k refresh {{.*}} ok
// CHECK: step 2 a_names_it_again: full (the edited files now use an instance before the kept file that used it first) {{.*}} fg a.k refresh {{.*}} the whole check waits); ok
// CHECK: step 4 an_edit_before_the_whole_check: full (the edited files now use an instance before the kept file that used it first) {{.*}} fg a.k refresh {{.*}} the whole check waits); fg b.k full {{.*}} ok
// CHECK: step 5 after: refresh {{.*}} ok

// A file's first extension of a class that another file declares. Another edit is
// re-checked in place, and the whole check still follows. An edit of the member's
// body needs none
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/extension_added %t.e/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/whole_due_extend.replay --scratch %t.e/scratch | %FileCheck %s --check-prefix=EXTEND --implicit-check-not=DIFFERS
// EXTEND: step 1 extension_added_and_its_body: full (the edit extends a record of a file outside its refresh set) {{.*}} fg ext.k refresh {{.*}} the whole check waits); fg ext.k refresh {{.*}} the whole check waits); ok
// EXTEND: step 2 member_body: refresh {{.*}} fg ext.k refresh {{.*}} ok
// EXTEND: step 3 member_body_fails: refresh {{.*}} fg ext.k refresh {{.*}} ok
