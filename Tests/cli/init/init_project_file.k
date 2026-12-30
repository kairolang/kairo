// The project --init creates has its own kairo_compile.json, so that the
// language server names its modules from it, inside another project too. It is
// the file --emit-project writes for the project's own command line

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo_bin --init %t/demo | %FileCheck %s
// CHECK: created {{.*}}demo/kairo_compile.json
// RUN: cp %t/demo/kairo_compile.json %t/written
// RUN: cd %t/demo && %kairo_bin source/main.k -I include --emit-project
// RUN: cmp %t/written %t/demo/kairo_compile.json
