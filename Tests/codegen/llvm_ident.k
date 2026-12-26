// The IR and the object of a Kairo file name kairo as their compiler, by the
// release alone: a build's date would make two builds of one source differ.
// The same with and without -g and at every -O. A C++ file that kcc compiles
// names clang.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 --emit llvm-ir -o %t.d/o0.ll
// RUN: %FileCheck %s --input-file %t.d/o0.ll
// RUN: %kairo %s -O2 -g --emit llvm-ir -o %t.d/o2.ll
// RUN: %FileCheck %s --input-file %t.d/o2.ll
// CHECK:     !llvm.ident = !{![[N:[0-9]+]]}
// CHECK:     ![[N]] = !{!"kairo version {{[0-9]+\.[0-9]+\.[0-9]+}}"}
// CHECK-NOT: clang version
//
// RUN: echo 'int f() { return 1; }' > %t.d/f.cpp
// RUN: %if kcc %{ %kcc -S -emit-llvm %t.d/f.cpp -o %t.d/f.ll %}
// RUN: %if kcc %{ %FileCheck %s --check-prefix=CXX --input-file %t.d/f.ll %}
// CXX: !{!"clang version
