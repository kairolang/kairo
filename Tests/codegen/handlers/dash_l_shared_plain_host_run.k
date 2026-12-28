// A shared library with a crash handler takes the checks of a C++ host that
// includes its header, and of no other: a host that has its checks from another
// library's header, or from a Kairo file it includes, ends them in its own
// runtime, and with them the library's, which calls the functions the host has.

fn main() { }

// CHECK-NOT: handler:
// CHECK: index 9 is out of bounds for length 4
// CHECK: status 134
// CHECK: index 5 is out of bounds for length 3
// CHECK: status 134
// CHECK-NOT: handler:
// MARK: kairo_rt_library_handler
// NONE-NOT: kairo_rt_library_handler

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-nm, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{runs} = { %t.d/app; echo "status $?"; %t.d/app x; echo "status $?"; } 2>&1
// RUN: %kairo %S/inputs/dash_l_shared.k -I %S/inputs --shared --emit-headers=%t.d/hs -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %S/inputs/dash_l_plain.k -I %S/inputs --shared --emit-headers=%t.d/h -o %t.d/libplain.so --cache-dir %t.d/c
// RUN: %kcc -std=c++23 -DHEADER -I %t.d/h %S/inputs/dash_l_plain.cc -L %t.d -lplain -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/app && %kcc -std=c++23 -I %S/inputs %S/inputs/dash_l_plain.cc -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s

// The object says which header it includes, with another library's first too.
// RUN: %kcc -std=c++23 -c -I %t.d/hs %S/inputs/dash_l_shared_host.cc -o %t.d/host.o
// RUN: %nm %t.d/host.o | %FileCheck %s --check-prefix=MARK
// RUN: %kcc -std=c++23 -c -DHEADER -I %t.d/h -I %t.d/hs %S/inputs/dash_l_plain.cc -include dash_l_plain.hh -include dash_l_shared.hh -o %t.d/both.o
// RUN: %nm %t.d/both.o | %FileCheck %s --check-prefix=MARK
// RUN: %kcc -std=c++23 -c -DHEADER -I %t.d/h %S/inputs/dash_l_plain.cc -o %t.d/plain.o
// RUN: %nm %t.d/plain.o | %FileCheck %s --check-prefix=NONE
