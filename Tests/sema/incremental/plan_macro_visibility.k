// Incremental Sema, the re-check plan: a macro's visibility is part of its
// file's macros, so a change to it re-checks the files that import it (R7).
//
// inputs/plan_macro_vis: a.k and b.k each define a `pub` m!, main.k imports
// both by wildcard and uses m!. With both in reach the use is ambiguous and
// the run stops before Sema, so the first step makes b.k's `priv`: a.k's m!
// (an i32) is the one main.k expands. Moving `pub` from a.k to b.k makes
// b.k's (a bool) the one, and main.k fails to type-check.
// No edit touches main.k or the text after `macro`, so only the visibility
// tells the plan that main.k reads something new. Each step's diagnostics
// are compared with a run that has no switch at all.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/plan_macro_vis %t.d/s
// RUN: sed -e 's/^pub macro/macro/' %t.d/s/b.k > %t.d/u && mv %t.d/u %t.d/s/b.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t.d/o
// RUN: %FileCheck %s --allow-empty --check-prefix=QUIET --input-file=%t.d/e
// NONE: incremental: plan: re-check all {{[0-9]+}} modules (no record)
// QUIET-NOT: error
//
// `pub` deleted from a.k and written on b.k: a.k's m! is its file's default,
// `priv`, and b.k's is in reach.
// RUN: sed -e 's/^pub macro/macro/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: sed -e 's/^macro/pub macro/' %t.d/s/b.k > %t.d/u && mv %t.d/u %t.d/s/b.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=DEL --input-file=%t.d/o
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.d/e
// DEL: incremental: plan: re-check 3 of {{[0-9]+}} modules
// DEL-NEXT: incremental: plan: a: R0 edited
// DEL-NEXT: incremental: plan: b: R0 edited
// DEL-NEXT: incremental: plan: main: R7 macros of a
// DEL-NEXT: incremental: plan: verified
// DIAG: main.k:5:12: error [SC067E]: arithmetic requires numeric operands
//
// `pub` written again on a.k: both m! are in reach, and main.k's use is
// ambiguous. The preprocessor reports it, so the run stops before Sema and
// keeps the last record.
// RUN: sed -e 's/^macro/pub macro/' %t.d/s/a.k > %t.d/u && mv %t.d/u %t.d/s/a.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=ADD --input-file=%t.d/o
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --check-prefix=AMB --input-file=%t.d/e
// AMB: main.k:5:12: error [R016E]: ambiguous import: macro 'm!' is brought by more than one wildcard import
// ADD: incremental: plan: none (the run stopped before Sema)
//
// b.k's `pub` replaced by a written `priv`: the same as deleting it, so
// a.k's m! is the one again.
// RUN: sed -e 's/^pub macro/priv macro/' %t.d/s/b.k > %t.d/u && mv %t.d/u %t.d/s/b.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=PRIV --input-file=%t.d/o
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
// RUN: %FileCheck %s --allow-empty --check-prefix=QUIET --input-file=%t.d/e
// PRIV: incremental: plan: re-check 3 of {{[0-9]+}} modules
// PRIV-NEXT: incremental: plan: a: R0 edited
// PRIV-NEXT: incremental: plan: b: R0 edited
// PRIV-NEXT: incremental: plan: main: R7 macros of a
// PRIV-NEXT: incremental: plan: verified
