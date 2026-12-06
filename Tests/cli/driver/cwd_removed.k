// A compile started in a directory that was removed after the shell entered
// it is an error naming that directory, never an internal compiler error;
// so is --init there, which creates the project in the current directory.
// --working-dir replaces the removed cwd before anything reads it, so that
// compile goes through. kcc: cli/kcc/kcc_cwd_removed.k.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/w1 %t.d/w2 %t.d/w3
// Each compile runs in a subshell: bash keeps a cd across RUN lines.
// RUN: (cd %t.d/w1 && rmdir %t.d/w1 && %kairo %s -o %t.d/m; echo "exit=$?") 2>&1 | %FileCheck %s
// RUN: (cd %t.d/w2 && rmdir %t.d/w2 && %kairo --working-dir=%S --type-check-only %s)
// RUN: (cd %t.d/w3 && rmdir %t.d/w3 && %kairo --init; echo "exit=$?") 2>&1 | %FileCheck %s --check-prefix=INIT
// CHECK-NOT: Internal Compiler Error
// CHECK: error [U001E]: cannot read the current directory '{{.*}}w1': it was removed or is not accessible
// CHECK-NOT: Internal Compiler Error
// CHECK: exit=1
// INIT-NOT: Internal Compiler Error
// INIT: error [U001E]: cannot read the current directory '{{.*}}w3': it was removed or is not accessible
// INIT: exit=1
