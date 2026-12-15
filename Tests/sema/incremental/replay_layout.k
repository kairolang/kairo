// Incremental Sema, phase 4, re-checking in place: the layout error of a
// generic record's instance (SC442E) is reported once, at the instance's
// first use. A re-check of the file that holds that use reports it again,
// at the use's new line; a re-check of another file keeps it; and it goes
// and comes with the layout of the argument or of the pattern. Every step
// equals a fresh run (Scripts/incr_replay_check.py).

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/layout/s %t.d/p/s
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/layout.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS

// The error the steps are about is there to lose.
// RUN: rm -rf %t.one && cp -r %S/inputs/layout/s %t.one
// RUN: { %kairo --type-check-only %t.one/main.k -I %t.one 2>&1 || true; } | %FileCheck %s --check-prefix=ERR

// ERR: a.k:4:{{[0-9]+}}: error [SC442E]: 'y' in 'Mid<Al0>' is at offset 8

// CHECK: step 1 a_body: refresh (2 of {{[0-9]+}} files) {{.*}} ok
// CHECK: step 2 a_body_moves_the_use: refresh (2 of {{[0-9]+}} files) {{.*}} ok
// CHECK: step 3 a_stops_naming_it: {{.*}} ok
// CHECK: step 4 a_names_it_again: {{.*}} ok
// CHECK: step 5 main_body: refresh (1 of {{[0-9]+}} files) {{.*}} ok
// CHECK: step 6 argument_layout_fixed: refresh {{.*}} ok
// CHECK: step 7 argument_layout_broken: refresh {{.*}} ok
// CHECK: step 8 pattern_fixed: refresh {{.*}} ok
