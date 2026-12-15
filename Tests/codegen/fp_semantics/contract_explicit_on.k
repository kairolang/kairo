// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-musl --mcpu=baseline --fp-contract=on --cache-dir %t.d/base
// RUN: %FileCheck %s --check-prefixes=CHECK,BASE < %t.d/base/contract_explicit_on.ll
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-musl --mcpu=haswell --fp-contract=on --cache-dir %t.d/hsw
// RUN: %FileCheck %s --check-prefixes=CHECK,HSW < %t.d/hsw/contract_explicit_on.ll
// RUN: rm -f %t.exe
// RUN: %if host-x86_64 %{ %kairo %s -O2 --mcpu=baseline --fp-contract=on -o %t.exe %}
// RUN: %if host-x86_64 %{ %t.exe | %FileCheck %s --check-prefix=OUT %}
//
// A written `--fp-contract=on` is the default's rule: a multiply and an
// add fuse only where the function's features have a fused multiply-add,
// so a function at a level without one folds `0.1 * 10.0 - 1.0` to the
// value its own run-time code gives (0), and one with it to the fused
// value (2^-54).

import std::io

// CHECK-LABEL: define {{.*}}@{{.*}}folded{{.*}}(
// BASE: ret double 0.000000e+00
// HSW: ret double f0x3C90000000000000
pub fn folded() -> f64 {
    var a = 0.1
    return a * 10.0 - 1.0
}

// CHECK-LABEL: define {{.*}}@{{.*}}at_run_time{{.*}}(
// BASE-NOT: fmuladd
// BASE-NOT: @llvm.fma
// HSW: @llvm.fmuladd.f64
pub fn at_run_time(a: f64) -> f64 {
    return a * 10.0 - 1.0
}

// OUT: same 0 0
fn main() -> i32 {
    var x = 0.1
    io::println(f"same {folded()} {at_run_time(x)}")
    return 0
}
