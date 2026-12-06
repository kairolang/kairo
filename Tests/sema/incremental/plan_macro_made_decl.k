// Incremental Sema, the re-check plan: a declaration a macro makes is hashed
// by what the expansion produced, not by the invocation's text. Every token
// of an expansion reads at the invocation, so the text alone stays `mk!()`
// whatever the macro's body says.
//
// inputs/plan_macro_made: a.k defines a `pub` mk! that declares f with a
// default argument; b.k imports a.k and invokes mk!; main.k imports only b.k
// and calls f(). a.k is not in main.k's surface, so the macro hash (R7) does
// not reach main.k: only f's own facts in b.k can.
// The edit drops the default from mk!'s body, and main.k's call loses its
// argument. Each step's diagnostics are compared with a run that has no
// switch at all.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/plan_macro_made %t.d/s
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t.d/o
// NONE: incremental: plan: re-check all {{[0-9]+}} modules (no record)
//
// The default deleted in mk!'s body: b.k's f changed, and main.k reads it.
// RUN: sed -e 's/x: i32 = 1/x: i32/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=DEL --input-file=%t.d/o
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.d/e
// DEL-NOT: verify FAILED
// DEL: incremental: plan: re-check 3 of {{[0-9]+}} modules
// DEL-NEXT: incremental: plan: a: R0 edited
// DEL-NEXT: incremental: plan: b: R7 macros of a
// DEL-NEXT: incremental: plan: main: R{{[0-9]}}
// DEL-NEXT: incremental: plan: verified
// DIAG: main.k:4:12: error [SC021E]: missing argument for parameter 'x'
//
// The default written again: main.k's call is fine once more.
// RUN: sed -e 's/x: i32)/x: i32 = 1)/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=ADD --input-file=%t.d/o
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// ADD-NOT: verify FAILED
// ADD: incremental: plan: re-check 3 of {{[0-9]+}} modules
// ADD-NEXT: incremental: plan: a: R0 edited
// ADD-NEXT: incremental: plan: b: R7 macros of a
// ADD-NEXT: incremental: plan: main: R{{[0-9]}}
// ADD-NEXT: incremental: plan: verified
