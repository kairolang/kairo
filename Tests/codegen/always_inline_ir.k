// `@always_inline` is LLVM's `alwaysinline` on the function, on its
// declaration and its definition alike, and the call is inlined even with
// the optimizer off.

@always_inline
fn mix(a: i32, b: i32) -> i32 { return a * 31 + b }

class Acc {
    var v: i32 = 0

    @always_inline
    fn add(self, n: i32) { self.v += n }
}

fn main() -> i32 {
    var acc = Acc()
    acc.add(mix(1, 2))
    return acc.v - 33
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: __attribute{{(__)?}}((always_inline)){{.*}}mix(
// CXX-DAG: __attribute{{(__)?}}((always_inline)){{.*}}add(

// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -finfer-purity --emit=llvm-ir -O0 --target=x86_64-linux-gnu --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IR < %t.d/ir/always_inline_ir.ll
// IR-DAG: define {{.*}}@_ZN16always_inline_ir3mixEii({{.*}}) {{.*}}#[[AI:[0-9]+]]
// IR-DAG: define {{.*}}@_ZN16always_inline_ir3Acc3addEi({{.*}}) {{.*}}#[[AM:[0-9]+]]
// IR-DAG: attributes #[[AI]] = {{{.*}}alwaysinline
// IR-DAG: attributes #[[AM]] = {{{.*}}alwaysinline
// RUN: %FileCheck %s --check-prefix=MAIN < %t.d/ir/always_inline_ir.ll
// MAIN: define {{.*}}i32 @main(
// MAIN-NOT: call {{.*}}3mixEii
// MAIN-NOT: call {{.*}}3addEi
// MAIN: ret i32

// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe
