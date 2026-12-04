// build.py without --single (the pipeline) checks a --target's cross LLVM
// against its sources before building. One that is out of date is rebuilt
// only as --stale-llvm says; with no flag a terminal is asked (Enter links
// with the built one) and a run with no terminal rebuilds. One that was never
// built is built whatever the flag. LLVM 23 writes VCSRevision.h's revision
// as a raw string, R"(<sha>)", and the commit read from it is the bare sha.
// inputs/build_stale_llvm_pipeline/check.py runs the check on a fake tree
// with the ninja check and the rebuild stubbed; nothing is built.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/build_stale_llvm_pipeline/check.py %S/../../.. %t.d | %FileCheck %s
// CHECK: raw f71528dff6e1811ced6cdb659f73903f30038756
// CHECK-NEXT: raw fresh: use
// CHECK-NEXT: current: ready=True
// CHECK-NEXT: warning: the cross LLVM for x86_64-linux-musl is out of date with its sources (ninja has work to do) (build/cross-llvm/x86_64-linux-musl)
// CHECK-NEXT: flag use: ready=True
// CHECK-NEXT: warning: the cross LLVM
// CHECK-NEXT: pipeline: rebuilding x86_64-linux-musl's LLVM with
// CHECK-NEXT: rebuild: cross_llvm.py x86_64-linux-musl
// CHECK-NEXT: flag rebuild: ready=True
// CHECK-NEXT: warning: the cross LLVM
// CHECK-NEXT: asked: rebuild LLVM for x86_64-linux-musl, or link with the built one? [r/L]
// CHECK-NEXT: enter: ready=True
// CHECK-NEXT: warning: the cross LLVM
// CHECK-NEXT: asked: rebuild LLVM
// CHECK-NEXT: pipeline: rebuilding
// CHECK-NEXT: rebuild: cross_llvm.py
// CHECK-NEXT: r: ready=True
// CHECK-NEXT: warning: the cross LLVM
// CHECK-NEXT: pipeline: rebuilding
// CHECK-NEXT: rebuild: cross_llvm.py
// CHECK-NEXT: no terminal: ready=True
// CHECK-NEXT: pipeline: rebuilding
// CHECK-NEXT: rebuild: cross_llvm.py
// CHECK-NEXT: not built: ready=True
// CHECK-NOT: NOT ASKED
