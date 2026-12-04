// Above -O0 guard-hoist (Optimize/GuardHoist.k) tests once, ahead of an
// `if`, a guard both arms open with. Both arms of merge store `arr[k]`, so
// the store's bounds check is the same in each: tested once, the arms keep
// one store between them and the branch on `temp[i] <= temp[j]` becomes a
// select (llvm.smin.i32), with the two index updates adding the
// comparison's 0 or 1. --disable-kairo-pass=guard-hoist leaves the branch.
//
// split stores into a different slice in each arm: the two checks test
// different lengths, so each arm keeps its own.

@no_inline
fn merge(arr: [i32;], temp: [i32;], mid: usize, right: usize) {
    var i: usize = 0
    var j        = mid + 1
    var k: usize = 0
    while i <= mid && j <= right {
        if temp[i] <= temp[j] {
            arr[k] = temp[i]
            i += 1
        } else {
            arr[k] = temp[j]
            j += 1
        }

        k += 1
    }
}

@no_inline
fn split(neg: [i32;], pos: [i32;], src: [i32;], n: usize) {
    for var k: usize = 0; k < n; k += 1 {
        if src[k] < 0 {
            neg[k] = src[k]
        } else {
            pos[k] = src[k]
        }
    }
}

fn main() -> i32 {
    var t:  [i32]  = [1, 3, 5, 2, 4, 6]
    var a          = [i32]::filled(6, 0)
    var b          = [i32]::filled(6, 0)
    var sa: [i32;] = a[..]
    var sb: [i32;] = b[..]
    var st: [i32;] = t[..]
    merge(sa, st, 2, 5)
    split(sa, sb, st, 6)
    return a[4] + b[5]
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.on %t.off
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.on
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.off --disable-kairo-pass=guard-hoist
// RUN: %FileCheck %s --check-prefix=ON < %t.on/guard_hoist_select.ll
// RUN: %FileCheck %s --check-prefix=OFF < %t.off/guard_hoist_select.ll
// RUN: %kairo --print-kairo-passes -O2 | %FileCheck %s --check-prefix=LIST
// RUN: %kairo --print-kairo-passes -Os | %FileCheck %s --check-prefix=LIST
// RUN: %kairo --print-kairo-passes -O0 | %FileCheck %s --check-prefix=LIST0

// ON-LABEL: define {{.*}}@_ZN18guard_hoist_select5mergeE
// ON-NOT:   {{^}}}
// ON:       call i32 @llvm.smin.i32(
// ON-NOT:   {{^}}}
// ON:       zext i1
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN18guard_hoist_select5splitE
// ON-NOT:   {{^}}}
// ON-DAG:   call void @_ZN7builtin10containers5slice10index_failEmm(i64 {{.*}}, i64 {{.*}}%neg.coerce1)
// ON-DAG:   call void @_ZN7builtin10containers5slice10index_failEmm(i64 {{.*}}, i64 {{.*}}%pos.coerce1)
// ON:       {{^}}}

// OFF-LABEL: define {{.*}}@_ZN18guard_hoist_select5mergeE
// OFF-NOT:   @llvm.smin.i32
// OFF:       {{^}}}

// LIST:  alloc-split      peephole
// LIST:  guard-hoist      peephole                 on
// LIST0: guard-hoist      peephole                 off
