// sys::watch's separation (SYSGEN-4 R9, the design's Tests/sys/bench row):
// importing sys::fs or sys::poll costs the compiler the same whether
// watch.k is in the sys tree or not, since neither imports it (fs reaches
// the stand-in through a hook watch sets), and a file importing only
// sys::watch stays within 1.5 times the instructions and 1.2 times the
// memory of one importing sys::fs. separation.py measures, as os's
// separation was measured: the compiler's user-space instructions under
// perf and its peak memory.

// REQUIRES: host-linux, host-x86_64, perf
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: cp -r %t/sys %t/without && rm %t/without/watch.k
// RUN: python3 %S/separation.py --sys %t/sys --without %t/without --tmp %t -- %kairo | %FileCheck %s
// CHECK: fs: the same with watch True
// CHECK: poll: the same with watch True
// CHECK: watch: within its bounds True

// No generated module but watch.k names it: fs, handle and poll reach it
// through no import.
// RUN: not grep -l "import module::watch" %t/sys/*.k %t/sys/standin/*.k
