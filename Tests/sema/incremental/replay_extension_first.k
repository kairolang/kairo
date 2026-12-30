// Incremental Sema, two tiers: a file that is edited to ask for a conformance or
// to extend a type, where another file asks the same and was checked before or
// after it. Each step prints what a fresh run does
// (Scripts/fuzz.py replay)

// k.k does not import w.k's extension: whether its question is answered is the
// order of the files
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/extension_first %t.d/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/extension_first.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 e_asks: {{.*}} ok
// CHECK: step 2 e_a_member_body: {{.*}} ok
// CHECK: step 3 e_stops: {{.*}} ok

// k.k's first extension of a type of lib.k, which does not import it: k.k is
// reported first, and the whole check follows
// RUN: rm -rf %t.e && mkdir -p %t.e/p && cp -r %S/inputs/extension_reads %t.e/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.e/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/extension_reads.replay --scratch %t.e/scratch | %FileCheck %s --check-prefix=EXTEND --implicit-check-not=DIFFERS
// EXTEND: step 1 v_imports_what_k_does: full {{.*}} ok
// EXTEND: step 2 k_extends_a_type_v_asked_about: full (the edit extends a record of a file outside its refresh set) {{.*}} fg k.k refresh {{.*}} the whole check waits); ok
// RUN: rm -rf %t.f && mkdir -p %t.f/p && cp -r %S/inputs/extension_reads %t.f/p/s
// RUN: python3 %S/../../../Scripts/fuzz.py replay --kairo %kairo_bin --root %t.f/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/extension_reads_impl.replay --scratch %t.f/scratch | %FileCheck %s --check-prefix=IMPL --implicit-check-not=DIFFERS
// IMPL: step 1 v_imports_what_k_does: full {{.*}} ok
// IMPL: step 2 k_implements_for_another: full (the edit extends a record of a file outside its refresh set) {{.*}} fg k.k refresh {{.*}} the whole check waits); ok
