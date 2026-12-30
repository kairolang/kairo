// An update through the binder `*x` of a loop over atomic elements is one atomic
// operation.

import std::io::println

@no_inline
fn bump_all(r: *[atomic i64; 3]) {
    for *x in *r {
        *x += 1
    }
}

fn main() -> i32 {
    var a: [atomic i64; 3] = [1, 2, 3]
    bump_all(&a)
    println(f"{a[0]} {a[1]} {a[2]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 2 3 4
//
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/loop_pointer_update.ll
// IR-LABEL: define {{.*}}@_ZN19loop_pointer_update8bump_all
// IR: atomicrmw add {{.*}} seq_cst
