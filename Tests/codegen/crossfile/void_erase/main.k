import lib::*

fn main() -> i32 {
    var f: fn(void, i32) -> i32 = log
    var m = Marker {}
    // 1 + 2 + 3 + (4 + 5) == 15, called in that order
    var r = log((), 1) + log(m, 2) + f((), 3) + log((), 4, 5)
    if seen != 123 {
        return 1
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// The importer calls lib's twin, which takes the one `i32`: no slot for the
// `void` argument. The `fn` value is `log` itself, with its full signature.
//
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe; test $? -eq 15
// RUN: %kairo %s -O0 --emit=llvm-ir --target=aarch64-linux-gnu --cache-dir %t.d/ir
// RUN: %FileCheck %s < %t.d/ir/main.ll
// CHECK: define {{.*}}@_ZN5main_4mainEv(
// CHECK: call {{.*}}@_ZN3lib{{[0-9]+}}__kairo_erased_log_0Ei(i32 {{.*}}1)
