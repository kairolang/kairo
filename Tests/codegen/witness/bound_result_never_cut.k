// The calls of bound_result_instance_run.k, each compiled alone. One prints the
// value whole or is an error at the instance, and never a value cut to the type
// that the generic body was checked with

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.member %t.inferred %t.picked %t.above %t.twice
// RUN: rm -f %t.item %t.me %t.own
// RUN: { %kairo %S/bound_result_instance_run.k -DMEMBER -o %t.member --cache-dir %t.d && %t.member || true; } 2>&1 | %FileCheck %s --check-prefix=MEMBER
// MEMBER: {{^member 700 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DINFERRED -o %t.inferred --cache-dir %t.d && %t.inferred || true; } 2>&1 | %FileCheck %s --check-prefix=INFERRED
// INFERRED: {{^inferred 700 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DPICKED -o %t.picked --cache-dir %t.d && %t.picked || true; } 2>&1 | %FileCheck %s --check-prefix=PICKED
// PICKED: {{^picked 701 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DABOVE -o %t.above --cache-dir %t.d && %t.above || true; } 2>&1 | %FileCheck %s --check-prefix=ABOVE
// ABOVE: {{^above 702 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DTWICE -o %t.twice --cache-dir %t.d && %t.twice || true; } 2>&1 | %FileCheck %s --check-prefix=TWICE
// TWICE: {{^twice 702 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DITEM -o %t.item --cache-dir %t.d && %t.item || true; } 2>&1 | %FileCheck %s --check-prefix=ITEM
// ITEM: {{^item 700 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DME -o %t.me --cache-dir %t.d && %t.me || true; } 2>&1 | %FileCheck %s --check-prefix=ME
// ME: {{^me 703 7$|gives this value another type than the generic body}}
// RUN: { %kairo %S/bound_result_instance_run.k -DOWN -o %t.own --cache-dir %t.d && %t.own || true; } 2>&1 | %FileCheck %s --check-prefix=OWN
// OWN: {{^own 704 7$|gives this value another type than the generic body}}
