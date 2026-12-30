// Lib/rt/panic_sites.c's four functions: the first record with an id, the
// text of every distinct one, a text cut at the buffer's end, the tables that
// stay off the list (empty, a second one over the same records, a removed
// one), and lookups in a child forked while another thread held the lock.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc --target=x86_64-linux-gnu -O1 %S/inputs/sites_table.c %S/../../../Lib/rt/panic_sites.c -o %t.d/app
// RUN: %t.d/app > %t.d/out
// RUN: %FileCheck %s --match-full-lines < %t.d/out
//
// CHECK: find 2: 1 2 a.k:4000000000:1
// CHECK-NEXT: text 1: 23 23 [ at a.k:10:2 | b.k:11:3]
// CHECK-NEXT: find 0: 0 99 untouched:99:99
// CHECK-NEXT: find 7: 0 99 untouched:99:99
// CHECK-NEXT: text 0: 0 0 []
// CHECK-NEXT: text 7: 0 0 []
// CHECK-NEXT: cut: 23 [ at a.##]
// CHECK-NEXT: text 1: 23 23 [ at a.k:10:2 | b.k:11:3]
// CHECK-NEXT: text 3: 11 11 [ at c.k:1:1]
// CHECK-NEXT: find 1: 0 99 untouched:99:99
// CHECK-NEXT: find 3: 1 3 c.k:1:1
// CHECK-NEXT: find 3: 0 99 untouched:99:99
// CHECK-NEXT: forks: ok
