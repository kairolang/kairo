// OsString::from_wide of a 64-unit name stays within an instruction budget
// per call: all ASCII (one kernel call), mixed (a non-ASCII letter every
// eight units: the kernel only where an ASCII run starts) and all CJK (no
// kernel call). Before the kernels the three took 1527, 1991 and 3486.

// REQUIRES: shell, host-linux, host-x86_64, perf, run-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 %S/../dispatch/lib/wide_prog.k -o %t/wide
// RUN: python3 %S/wide_cost.py %t/wide ascii=224 mixed=1768 cjk=3382 | %FileCheck %s
// CHECK: ascii: within 224{{$}}
// CHECK: mixed: within 1768{{$}}
// CHECK: cjk: within 3382{{$}}
