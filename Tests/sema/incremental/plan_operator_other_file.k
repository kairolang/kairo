// Incremental Sema, the re-check plan: an operator of class C (lib.k) defined
// out of line in another file (defs.k). Each use_*.k calls one operator form
// inside a `try` that catches E1: binary `+`, unary `-`, subscript `[]`,
// compound `*=`, postfix `++`, containment `in` and an explicit `as`. A
// call of a panicking `op as` is SC116E in every run, which leaves the
// comparison of incremental and clean diagnostics intact. No name node in those
// files is bound to the operator, and the operator's scope is lib's, while
// its definition, the declaration whose solved panic set changes, is listed
// under defs. Each call reads that panic set all the same.
//
// The body edit - a body-only edit of `op +` keeps every panic set: the plan
// holds defs alone and the proof passes.
//
// The panic edit - every operator panics with E2 instead of E1, and each
// use_*.k gets an unhandled-panic error. The plan names each of them by the
// signature of the operator it calls, and the proof passes. Without a
// signature row from the operator call the plan holds defs alone, and the
// proof fails on use_binary.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/op_other_file %t.d/s
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t.d/o
//
// RUN: sed -e 's/    self.v += o/    self.v -= o/' %t.d/s/defs.k > %t.d/u && mv %t.d/u %t.d/s/defs.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=BODY --input-file=%t.d/o
//
// RUN: sed -e 's/panic E1 {}/panic E2 {}/' %t.d/s/defs.k > %t.d/u && mv %t.d/u %t.d/s/defs.k
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --incr-verify --print-incr-plan > o 2> e || true; }
// RUN: %FileCheck %s --check-prefix=PANIC --input-file=%t.d/o
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.d/e
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only > /dev/null 2> clean || true; }
// RUN: cmp %t.d/e %t.d/clean
//
// NONE: incremental: plan: re-check all {{[0-9]+}} modules (no record)
//
// BODY: incremental: plan: re-check 1 of {{[0-9]+}} modules
// BODY-NEXT: incremental: plan: defs: R0 edited
// BODY-NEXT: incremental: plan: verified
//
// PANIC: incremental: plan: re-check 8 of {{[0-9]+}} modules
// PANIC-NEXT: incremental: plan: defs: R0 edited
// PANIC-DAG: incremental: plan: use_binary: R3 signature of lib#class:C/fn:op +(self,i32)
// PANIC-DAG: incremental: plan: use_cast: R3 signature of lib#class:C/fn:op as(self)->i64
// PANIC-DAG: incremental: plan: use_compound: R3 signature of lib#class:C/fn:op *=(self,i32)
// PANIC-DAG: incremental: plan: use_contains: R3 signature of lib#class:C/fn:op in(self,i32)
// PANIC-DAG: incremental: plan: use_postfix: R3 signature of lib#class:C/fn:op r++(self)
// PANIC-DAG: incremental: plan: use_subscript: R3 signature of lib#class:C/fn:op [](self,i32)
// PANIC-DAG: incremental: plan: use_unary: R3 signature of lib#class:C/fn:op -(self)
// PANIC: incremental: plan: verified
//
// DIAG-DAG: use_binary.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_cast.k:{{[0-9]+}}:{{[0-9]+}}: error [SC116E]
// DIAG-DAG: use_cast.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_compound.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_contains.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_postfix.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_subscript.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
// DIAG-DAG: use_unary.k:{{[0-9]+}}:{{[0-9]+}}: error [SC221E]
