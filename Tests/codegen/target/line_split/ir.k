// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 --target=x86_64-linux-musl --mcpu=baseline --emit=llvm-ir --cache-dir %t.d/ir
// RUN: python3 %S/check_split.py %t.d/ir avx_line avx2 avx | %FileCheck %s --check-prefix=SPLIT
// RUN: python3 %S/check_split.py %t.d/ir avx1_line avx avx | %FileCheck %s --check-prefix=SPLIT
// RUN: cat %t.d/ir/*avx_line.ll | %FileCheck %s --check-prefix=LINE
// RUN: cat %t.d/ir/*avx_line.companion.ll | %FileCheck %s --check-prefix=COMP
// RUN: cat %t.d/ir/*avx_line.companion-avx.ll | %FileCheck %s --check-prefix=KEYED
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// The objects of a `@set_file_target` file in a baseline build. Its own
// functions are defined at the line's level, in its line object only. A
// baseline body it calls is defined in its companion, at the compile line's
// level, and the line object keeps a copy to inline. A body that takes a
// 256-bit vector by value is defined once per vector form, in the keyed
// companion, under a name with the form's tag: both line files below share
// the `avx` form.

import self::avx_line
import self::avx1_line
import self::base

// SPLIT: ok

// LINE-DAG: define {{.*}}summed{{.*}} #[[OWN:[0-9]+]]
// LINE-DAG: define available_externally {{.*}}sum4
// LINE-DAG: attributes #[[OWN]] = {{.*}}"target-features"="{{[^"]*}}+avx2
// LINE-DAG: dbl8{{[^ (]*}}.kl.avx
// LINE-NOT: llvm.global_ctors

// COMP-DAG: define weak_odr {{.*}}sum4
// COMP-NOT: define {{.*}}summed

// KEYED: define weak_odr hidden {{.*}}dbl8{{[^ (]*}}.kl.avx

fn main() -> i32 {
    var a: [f32; 4] = [1.0, 2.0, 3.0, 4.0]
    return base::sum4(&a) as i32
}
