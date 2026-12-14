// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 --target=x86_64-linux-musl --mcpu=baseline --emit=llvm-ir --cache-dir %t.d/ir
// RUN: cat %t.d/ir/*line.ll | %FileCheck %s --check-prefix=LINE
// RUN: cat %t.d/ir/*line.companion.ll | %FileCheck %s --check-prefix=COMP
// RUN: cat %t.d/ir/*ir.ll | %FileCheck %s --check-prefix=MAIN
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// The objects for a `@set_file_target` file's `inline` function whose body
// names a header function only the line's level declares: the function is
// defined once, as an ordinary function of the line object, at the line's
// level. Its companion and its importers only declare it.

import self::line

// LINE: define {{(dso_local )?}}{{.*}}float @{{[^(]*}}twice{{[^(]*}}({{.*}} #[[OWN:[0-9]+]]
// LINE: attributes #[[OWN]] = {{.*}}"target-features"="{{[^"]*}}+avx2

// COMP-NOT: define {{.*}}twice

// MAIN: declare {{.*}}twice
// MAIN-NOT: define {{.*}}twice

fn main() -> i32 {
    return unsafe line::twice(1.0) as i32
}
