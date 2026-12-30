// A C++ host that names a Kairo shared library with `-l` ends each crash in the
// library's handler: a check that fails in the library, and one in a template
// the host instantiates from the library's header. The host needs the runtime
// for that check, and has it from the library. A Kairo object or archive with no
// handler among the inputs, which brings the Kairo library, changes nothing.

fn main() { }

// CHECK: handler: index 5 is out of bounds for length 3
// CHECK-NEXT: status 7
// CHECK-NEXT: handler: index 9 is out of bounds for length 4
// CHECK-NEXT: status 7
// CHECK-NEXT: status 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{runs} = { %t.d/app 2>&1; echo "status $?"; %t.d/app 9 2>&1; echo "status $?"; %t.d/app 2 2>&1; echo "status $?"; }
// RUN: %kairo %S/inputs/dash_l_shared.k -I %S/inputs -O0 --shared --emit-headers=%t.d/h -o %t.d/libshared0.so --cache-dir %t.d/c
// RUN: %kcc -std=c++23 -O0 -I %t.d/h %S/inputs/dash_l_shared_host.cc -L %t.d -lshared0 -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: %kairo %S/inputs/dash_l_shared.k -I %S/inputs -O2 --shared --emit-headers=%t.d/h -o %t.d/libshared2.so --cache-dir %t.d/c
// RUN: %kcc -std=c++23 -O2 -I %t.d/h %S/inputs/dash_l_shared_host.cc -L %t.d -lshared2 -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: %kairo %S/inputs/dash_l_checks.k -c --emit-scope=inputs -o %t.d/checks.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/checks.a %t.d/checks.o
// RUN: env KAIRO_NO_CACHE=0 %kcc -std=c++23 -O0 -I %t.d/h %S/inputs/dash_l_shared_host.cc %t.d/checks.o -L %t.d -lshared0 -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 %kcc -std=c++23 -O2 -I %t.d/h %S/inputs/dash_l_shared_host.cc %t.d/checks.a -L %t.d -lshared2 -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
