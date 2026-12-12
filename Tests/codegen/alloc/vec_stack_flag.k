// vec-stack (Optimize/VecStack.k) runs once the inliner has finished: it is
// listed at vectorizer-start, directly before strip-mine, runs above -O0
// except under -Os / -Oz, and is turned off by name: with it off no vector
// is placed.

@no_inline
fn local_sum(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return v[0] + v[2]
}

fn main() -> i32 {
    return local_sum(1) - 4
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --print-kairo-passes -O0 | %FileCheck %s --check-prefix=O0
// O0:      vec-stack        vectorizer-start         off
// O0-NEXT: strip-mine       vectorizer-start
// RUN: %kairo --print-kairo-passes -O2 | %FileCheck %s --check-prefix=O2
// O2:      vec-stack        vectorizer-start         on
// O2-NEXT: strip-mine       vectorizer-start
// RUN: %kairo --print-kairo-passes -Os | %FileCheck %s --check-prefix=OS
// RUN: %kairo --print-kairo-passes -Oz | %FileCheck %s --check-prefix=OS
// OS:      vec-stack        vectorizer-start         off
// OS-NEXT: strip-mine       vectorizer-start
// RUN: %kairo --print-kairo-passes -O3 --disable-kairo-pass=vec-stack | %FileCheck %s --check-prefix=OFF
// OFF:      vec-stack        vectorizer-start         off
// OFF-NEXT: strip-mine       vectorizer-start

// REQUIRES: clang
// RUN: rm -rf %t.on %t.off
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.on
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.off --disable-kairo-pass=vec-stack
// RUN: %FileCheck %s --check-prefix=ON < %t.on/vec_stack_flag.ll
// RUN: %FileCheck %s --check-prefix=NONE --implicit-check-not=kairo.vec.placed < %t.off/vec_stack_flag.ll
// ON:   define {{.*}}@_ZN14vec_stack_flag9local_sumEi(
// ON:   !kairo.vec.placed
// NONE: define {{.*}}@_ZN14vec_stack_flag9local_sumEi(
