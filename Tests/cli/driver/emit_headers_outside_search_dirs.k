// A command-line input outside every search directory and library has no
// module path, so --emit-headers writes no header for it. That is a warning
// naming the -I that gives the file a module path, never a silent exit 0;
// the compile itself still succeeds. With that -I the header is written and
// the warning is gone.

pub fn solo_value() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.proj %t.elsewhere %t.out %t.out2 && mkdir -p %t.proj %t.elsewhere
// RUN: cp %s %t.proj/solo.k
// RUN: cd %t.elsewhere && %kairo --emit-headers %t.out --type-check-only %t.proj/solo.k > %t.log 2>&1
// RUN: %FileCheck %s --input-file=%t.log
// RUN: test -f %t.out/builtin.hh
// RUN: test ! -f %t.out/solo.hh
// RUN: cd %t.elsewhere && %kairo -I %t.proj --emit-headers %t.out2 --type-check-only %t.proj/solo.k > %t.log2 2>&1
// RUN: %FileCheck %s --check-prefix=FIXED --allow-empty --input-file=%t.log2
// RUN: test -f %t.out2/solo.hh
// CHECK: solo.k:1:1: warning [U026W]: --emit-headers writes no header for '{{.*}}.proj/solo.k': it is outside every search directory; add '-I {{.*}}.proj'
// FIXED-NOT: U026W
