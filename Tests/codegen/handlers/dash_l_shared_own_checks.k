// A program linked to a Kairo shared library that has no crash handler keeps the
// functions its checks call: a library built anew without a check of its own
// does not have them. A Kairo program and a C++ host of an emitted header,
// whether `-l` or a path names the library.

ffi "c" import "stdlib.h"

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    return a[unsafe atoi(getenv("CASE")) as usize]
}

// OWN: {{^[0-9a-f]+}} T kairo_rt_index_fail
// CHECK: index 9 is out of bounds for length 4
// CHECK: status 134

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d/in
// RUN: sed -e '/^@handler/d' -e '/^@no_warn/d' %S/inputs/dash_l_shared.k > %t.d/in/dash_l_shared.k
// RUN: %kairo %t.d/in/dash_l_shared.k -I %t.d/in --shared --emit-headers=%t.d/h -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %s -L %t.d -l shared -o %t.d/main --cache-dir %t.d/c
// RUN: %nm %t.d/main | %FileCheck %s --check-prefix=OWN
// RUN: %kairo %s %t.d/libshared.so -o %t.d/main_path --cache-dir %t.d/c
// RUN: %nm %t.d/main_path | %FileCheck %s --check-prefix=OWN
// RUN: %kcc -std=c++23 -I %t.d/h %S/inputs/dash_l_shared_host.cc -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/host
// RUN: %nm %t.d/host | %FileCheck %s --check-prefix=OWN
// RUN: { %t.d/host 9; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: %kcc -std=c++23 -I %t.d/h %S/inputs/dash_l_shared_host.cc %t.d/libshared.so -Wl,-rpath,%t.d -o %t.d/host_path
// RUN: %nm %t.d/host_path | %FileCheck %s --check-prefix=OWN
