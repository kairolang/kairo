// kcc links a C main with a Kairo library that `-l` finds, and the link takes
// the runtime the library calls: one with a crash handler, one that only
// panics, whose panic sites are the runtime's to look up, and one with only a
// check. It takes none for a
// library that calls nothing of it, nor for system libraries, nor for a
// shared library, which has its own.

fn main() { }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/lib %t.d/plain %t.d/shared
// RUN: %kairo %S/inputs/dash_l_lib.k -c --emit-scope=inputs -o %t.d/lib.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libchecks.a %t.d/lib.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_main.c -L %t.d/lib -lchecks -o %t.d/a.exe
// RUN: %t.d/a.exe 1
// RUN: { %t.d/a.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
// RUN: env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_main.c -L %t.d/lib -l:libchecks.a -o %t.d/n.exe
// RUN: { %t.d/n.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
// INDEX: handler: index 5 is out of bounds for length 3
// INDEX-NEXT: status 7

// RUN: %kairo %S/inputs/dash_l_panics.k -c --emit-scope=inputs -o %t.d/panics.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libpanics.a %t.d/panics.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_plain_main.c -L %t.d/lib -lpanics -o %t.d/p.exe
// RUN: %t.d/p.exe

// A library with only an index check, which defines nothing of the runtime.
// RUN: %kairo %S/inputs/dash_l_checks.k -c --emit-scope=inputs -o %t.d/only.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libonly.a %t.d/only.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_plain_main.c -L %t.d/lib -lonly -o %t.d/o.exe
// RUN: %t.d/o.exe

// After --pop-state the driver cannot tell which file -l finds: it offers the
// linker every file of the runtime a library can call.
// RUN: env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_plain_main.c -L %t.d/lib -Wl,--push-state,--pop-state -lpanics -o %t.d/u.exe
// RUN: %t.d/u.exe

// RUN: %kairo %S/inputs/dash_l_lib.k --shared -o %t.d/shared/libchecks.so --cache-dir %t.d/s
// RUN: cp %t.d/lib/libchecks.a %t.d/shared/libchecks.a
// RUN: %kcc %S/inputs/dash_l_main.c -L %t.d/shared -lchecks -Wl,-rpath,%t.d/shared -o %t.d/d.exe
// RUN: { %t.d/d.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
// RUN: %kcc '-###' %S/inputs/dash_l_main.c -L %t.d/shared -lchecks 2>&1 | %FileCheck %s --check-prefix=NONE
// RUN: %kcc -c %S/inputs/dash_l_plain.c -o %t.d/plain.o
// RUN: %llvm-ar rcs %t.d/plain/libplain.a %t.d/plain.o
// RUN: %kcc '-###' %S/inputs/dash_l_plain_main.c -L %t.d/plain -lplain -lm -lpthread 2>&1 | %FileCheck %s --check-prefix=NONE
// NONE-NOT: <kairo-library>
// NONE: {{-l(checks|plain)}}
// NONE-NOT: <kairo-library>
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_main.c -L %t.d/lib -lchecks 2>&1 | %FileCheck %s --check-prefix=TAKES
// TAKES: <kairo-library>
