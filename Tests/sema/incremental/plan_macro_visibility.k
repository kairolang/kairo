// Incremental Sema, the re-check plan: a macro's visibility is part of its
// file's macros, so a change to it re-checks the files that import it (R7).
//
// inputs/plan_macro_vis: a.k and b.k each define a `pub` m!, main.k imports
// both by wildcard and uses m!. With both in reach the use is ambiguous;
// once a.k's is out of reach, b.k's (a bool) is the one main.k expands, and
// main.k fails to type-check.
// No edit touches main.k or the text after `macro`, so only the visibility
// tells the plan that main.k reads something new. Each step's diagnostics
// are compared with a run that has no switch at all.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/plan_macro_vis %t.d/s
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t.d/o
// NONE: incremental: plan: re-check all {{[0-9]+}} modules (no record)
//
// `pub` deleted: m! is a.k's file's default, `priv`.
// RUN: sed -e 's/^pub macro/macro/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=DEL --input-file=%t.d/o
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.d/e
// DEL: incremental: plan: re-check 2 of {{[0-9]+}} modules
// DEL-NEXT: incremental: plan: a: R0 edited
// DEL-NEXT: incremental: plan: main: R7 macros of a
// DEL-NEXT: incremental: plan: verified
// DIAG: main.k:5:12: error [SC067E]: arithmetic requires numeric operands
//
// `pub` written again: both m! are in reach, and main.k's use is ambiguous.
// RUN: sed -e 's/^macro/pub macro/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=ADD --input-file=%t.d/o
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=AMB --input-file=%t.d/e
// AMB: main.k:5:12: error [R016E]: ambiguous import: macro 'm!' is brought by more than one wildcard import
// ADD-NOT: verify FAILED
// ADD: incremental: plan: {{.*}}verified
//
// `pub` replaced by a written `priv`: the same as deleting it.
// RUN: sed -e 's/^pub macro/priv macro/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=PRIV --input-file=%t.d/o
// RUN: cd %t.d && { %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.d/e
// PRIV: incremental: plan: re-check 2 of {{[0-9]+}} modules
// PRIV-NEXT: incremental: plan: a: R0 edited
// PRIV-NEXT: incremental: plan: main: R7 macros of a
// PRIV-NEXT: incremental: plan: verified
