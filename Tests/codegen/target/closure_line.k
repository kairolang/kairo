// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/ir 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not=error
// RUN: %FileCheck %s < %t.d/ir/closure_line.ll
//
// A closure in a file with a `@set_file_target` line is built at the file's
// level, the line's features included: its body calls a
// vendor intrinsic that needs them, and the backend builds it with them.

// DIAG-NOT: CL001E

@set_file_target("avx2")

ffi "c++" import "immintrin.h"

// CHECK: define {{.*}}@{{.*}}kern{{.*}}clE{{.*}} #[[CLO:[0-9]+]]
// CHECK: attributes #[[CLO]] = {{.*}}"target-features"="{{[^"]*}}+avx2
pub fn kern(a: *__m256i, b: *__m256i) {
    var f = fn (x: *__m256i, y: *__m256i) { *x = _mm256_add_epi8(*x, *y) }
    f(a, b)
}
