// A chain of imports deeper than --cmax-import-depth stops at R019E. The
// files the cut leaves unwalked are not a cycle: no I003E claims one. A chain
// under the limit reports nothing, and a real cycle is still reported as the
// cycle it is. The chain is inputs/depth_limit/m0 .. m5.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/depth_limit && { %kairo main.k --cmax-import-depth=3 --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=CUT --implicit-check-not=I003E
// CUT: error [R019E]: import depth limit (3) exceeded at '{{.*}}.k'; raise it with --cmax-import-depth=N

// RUN: cd %S/inputs/depth_limit && %kairo main.k --cmax-import-depth=20 --type-check-only 2>&1 | %FileCheck %s --check-prefix=UNDER --allow-empty --implicit-check-not=R019E --implicit-check-not=I003E
// UNDER-NOT: error

// RUN: cd %S/inputs/import_cycle/two && %kairo a.k --cmax-import-depth=20 --type-check-only 2>&1 | %FileCheck %s --check-prefix=CYCLE --implicit-check-not=R019E --implicit-check-not=I003E
// CYCLE: warning [R058W]: import cycle: a.k -> b.k -> a.k
