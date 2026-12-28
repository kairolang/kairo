// A C program that calls no check of its own leaves a Kairo shared library's
// failed check to the library's crash handler, a Kairo archive nothing refers to
// among the inputs too. One with a Kairo object whose check can fail ends that
// check in the program's runtime, and with it the library's, which calls the
// function the program has. An archive's member that is linked is such an object,
// and may have those functions itself; C++ code in an archive that includes the
// library's header changes nothing while it is not linked. A library ahead of the
// archive, among the inputs or in a raw linker word, a path or a `-l`, does not
// take the member's check, nor does one that has the checks' functions and no
// other file of the runtime. A link without the C library takes the library's
// functions.

fn main() { }

// LIB: handler: index 5 is out of bounds for length 3
// LIB-NEXT: status 7
// OWN-NOT: handler:
// OWN: index 5 is out of bounds for length 3
// OWN: status 134
// OWN: index 9 is out of bounds for length 3
// OWN: status 134
// OWN-NOT: handler:
// ONE: T kairo_rt_index_fail
// ONE-NOT: kairo_rt_index_fail

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, llvm-nm, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{lib} = { %t.d/app; echo "status $?"; } 2>&1
// DEFINE: %{own} = { %t.d/app; echo "status $?"; %t.d/app 9; echo "status $?"; } 2>&1
// RUN: %kairo %S/inputs/dash_l_shared.k -I %S/inputs --shared --emit-headers=%t.d/h -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %S/inputs/dash_l_checks.k -c --emit-scope=inputs -o %t.d/checks.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/checks.a %t.d/checks.o
// RUN: %kcc %S/inputs/dash_l_shared_main.c -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{lib} | %FileCheck %s --check-prefix=LIB
// RUN: rm %t.d/app && %kcc %S/inputs/dash_l_shared_main.c %t.d/libshared.so -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{lib} | %FileCheck %s --check-prefix=LIB
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_shared_main.c %t.d/checks.a -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{lib} | %FileCheck %s --check-prefix=LIB
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.o -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/libshared.so %t.d/checks.o -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.a -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.a %t.d/libshared.so -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: %kcc -std=c++23 -c -Dmain=host_main -I %t.d/h %S/inputs/dash_l_shared_host.cc -o %t.d/host.o
// RUN: %llvm-ar rcs %t.d/host.a %t.d/host.o
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.o %t.d/host.a -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c -Wl,%t.d/libshared.so %t.d/checks.a -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: %kcc -c %S/../../../Lib/rt/check_fail.c -o %t.d/check_fail.o
// RUN: %llvm-ar rcs %t.d/full.a %t.d/checks.o %t.d/check_fail.o
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c -Wl,--whole-archive,%t.d/full.a,--no-whole-archive -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.o %t.d/full.a %t.d/libshared.so -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: %nm %t.d/app | %FileCheck %s --check-prefix=ONE
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.a %t.d/host.a -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: printf 'int twice(int);\nvoid _start(void) { twice(1); }\n' > %t.d/bare.c
// RUN: env KAIRO_NO_CACHE=0 %kcc -nostdlib %t.d/bare.c %t.d/checks.o %t.d/libshared.so -o %t.d/bare
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/libshared.so %t.d/checks.a -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c -L %t.d -Wl,-lshared %t.d/checks.a -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
// RUN: %kcc -c %S/inputs/dash_l_shared.k -o %t.d/shared.o
// RUN: env KAIRO_NO_CACHE=0 %kcc -shared %t.d/shared.o -o %t.d/libobj.so
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc -DCHECKS %S/inputs/dash_l_shared_main.c %t.d/checks.a %t.d/libobj.so -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{own} | %FileCheck %s --check-prefix=OWN
