// vec-stack (Optimize/VecStack.k) does not run where code size comes
// first: in an optsize function (@cold_path), under -Os, and at -O0. None
// of those places a vector. plain_sum, the same vector in a plain function
// at -O2, is placed.

@no_inline
fn plain_sum(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return v[0] + v[2]
}

@cold_path @no_inline
fn small_sum(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return v[0] + v[2]
}

fn main() -> i32 {
    return plain_sum(1) + small_sum(1) - 8
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.o2 %t.os %t.o0
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.o2
// RUN: %kairo %s --emit=llvm-ir -Os --target=x86_64-linux-gnu --cache-dir %t.os
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-gnu --cache-dir %t.o0
// RUN: %FileCheck %s --check-prefix=O2 < %t.o2/vec_stack_skips.ll
// RUN: %FileCheck %s --check-prefix=NONE --implicit-check-not=kairo.vec.placed < %t.os/vec_stack_skips.ll
// RUN: %FileCheck %s --check-prefix=NONE --implicit-check-not=kairo.vec.placed < %t.o0/vec_stack_skips.ll

// O2-LABEL: define {{.*}}@_ZN15vec_stack_skips9plain_sumEi(
// O2:       !kairo.vec.placed
// O2-LABEL: define {{.*}}@_ZN15vec_stack_skips9small_sumEi(
// O2-NOT:   !kairo.vec.placed
// O2:       {{^}}}

// NONE: define {{.*}}@_ZN15vec_stack_skips9plain_sumEi(
