// A call newer than the build's floor is probed: its first failure tells
// whether the kernel has it. The probe and the EINTR retry are out of line
// (SYSGEN-4 R3), so the success path of rand::fill (getrandom, probed below
// Linux 3.17) is the call, its test and its branch: a 16-byte fill takes
// exactly the measured count. With the retry loop inline it took 24
// (baseline CPU, as %kairo builds).
// REQUIRES: host-linux, host-x86_64, perf
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 -DKAIRO_SYS_TEST %S/hot.k -o %t/hot_t
// RUN: python3 %S/run.py --check-instr --exe %t/hot_t rand=21 | %FileCheck %s
// CHECK: rand: within 21{{$}}
