// The U026W warning is for an input that -I would give a module path. It is
// quiet for an input inside a search directory (here the working directory),
// for one whose path a named library owns (`./builtin.k` would be the builtin
// library's module path, so it stays pathless under any -I), and under the
// language server's bridge flags, which ask for headers and never for a
// remedy.

pub fn quiet_value() -> i32 { return 3 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.proj %t.elsewhere %t.lib && mkdir -p %t.proj %t.elsewhere %t.lib
// RUN: cp %s %t.proj/solo.k
// RUN: cp %s %t.lib/builtin.k
// RUN: cd %t.proj && %kairo --emit-headers %t.o1 --type-check-only solo.k > %t.log1 2>&1
// RUN: test -f %t.o1/solo.hh
// RUN: cd %t.lib && %kairo --emit-headers %t.o2 --type-check-only builtin.k > %t.log2 2>&1
// RUN: cd %t.elsewhere && %kairo --emit-headers %t.o3 --emit-headers-line-directives --type-check-only %t.proj/solo.k > %t.log3 2>&1
// RUN: cd %t.elsewhere && %kairo --emit-headers %t.o4 --emit-headers-layout --type-check-only %t.proj/solo.k > %t.log4 2>&1
// RUN: cat %t.log1 %t.log2 %t.log3 %t.log4 | %FileCheck %s --allow-empty
// CHECK-NOT: U026W
