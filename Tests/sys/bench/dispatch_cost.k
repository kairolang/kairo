// A call through `cpu` selection costs nothing where the build's level
// decides it and one load and one indirect call where it dispatches (SYSGEN-4
// R3, 11.4): perf's user-space instruction count per call against a direct
// call of the same copy. On x86-64 the load folds into the call's memory
// operand, so the dispatched count equals the direct one.

// REQUIRES: shell, host-linux, host-x86_64, perf, run-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: cp -r %S/../../../Lib/sys %t/src
// RUN: cp %S/../dispatch/lib/disp.k %S/../dispatch/lib/disp_levels.k %t/src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t/src gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target x86_64-linux-musl --mcpu=x86-64-v4 -O2 %S/../dispatch/lib/cost_prog.k -o %t/folded
// RUN: %kairo --sys-dir %t/sys --target x86_64-linux-musl --mcpu=x86-64 -O2 %S/../dispatch/lib/cost_prog.k -o %t/dispatched
// RUN: python3 %S/dispatch_cost.py %t/folded %t/dispatched | %FileCheck %s
// CHECK: folded: within +0
// CHECK: dispatched: within +1
