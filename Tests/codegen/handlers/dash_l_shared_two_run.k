// A C++ host of two Kairo shared libraries, the first with no crash handler: a
// check that fails in the host, in the second library, or in the first ends in
// the second's handler. The host's own copy of the checks' functions stands
// before the libraries', and calls that handler.

fn main() { }

// CHECK: handler: index 5 is out of bounds for length 3
// CHECK-NEXT: status 7
// CHECK-NEXT: handler: index 9 is out of bounds for length 4
// CHECK-NEXT: status 7
// CHECK-NEXT: handler: index 5 is out of bounds for length 3
// CHECK-NEXT: status 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{runs} = { for c in 0 1 2; do %t.d/app $c; echo "status $?"; done; } 2>&1
// RUN: %kairo %S/inputs/dash_l_checks.k --shared -o %t.d/libchecks.so --cache-dir %t.d/c
// RUN: %kairo %S/inputs/dash_l_shared.k -I %S/inputs --shared --emit-headers=%t.d/h -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kcc -std=c++23 -I %t.d/h %S/inputs/dash_l_shared_two.cc -L %t.d -lchecks -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/app && %kcc -std=c++23 -I %t.d/h %S/inputs/dash_l_shared_two.cc %t.d/libchecks.so %t.d/libshared.so -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
