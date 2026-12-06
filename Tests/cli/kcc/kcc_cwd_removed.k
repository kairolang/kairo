// kcc started in a directory that was removed after the shell entered it
// reports the directory, never an internal compiler error, for a .k input
// and a C++ input alike. kairo: cli/driver/cwd_removed.k.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d/w1 %t.d/w2
// RUN: echo 'int main() { return 0; }' > %t.d/p.cc
// Each compile runs in a subshell: bash keeps a cd across RUN lines.
// RUN: (cd %t.d/w1 && rmdir %t.d/w1 && %kcc %s -o %t.d/m; echo "exit=$?") 2>&1 | %FileCheck %s --check-prefixes=CHECK,K
// RUN: (cd %t.d/w2 && rmdir %t.d/w2 && %kcc %t.d/p.cc -o %t.d/p; echo "exit=$?") 2>&1 | %FileCheck %s --check-prefixes=CHECK,CC
// CHECK-NOT: Internal Compiler Error
// K: error [U001E]: cannot read the current directory '{{.*}}w1': it was removed or is not accessible
// CC: error [U001E]: cannot read the current directory '{{.*}}w2': it was removed or is not accessible
// CHECK-NOT: Internal Compiler Error
// CHECK: exit=1
// a POSIX-only host state (a removed cwd, or `ln -s`, which the Windows shell copies)
// UNSUPPORTED: host-windows
