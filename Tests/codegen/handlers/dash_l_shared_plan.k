// `kcc -###` shows rt/check_fail.c's object where the link has it. It is an object
// of the link, before the program's own, when an object of the program calls the
// checks and a shared library has their functions too: in a C++ host, one with a
// handler of its own, and a program with a Kairo `main`. When only an archive's
// member calls them it is one of the Kairo library's lazy objects, which come
// ahead of a library given by path. With no such library it always is; the value
// of a linker flag, here the name the output gets, is none. A library that only
// the sysroot holds is one.

fn main() { }

// OBJ: {{ld.lld .*[^b] '<kairo-library>/check_fail\.o' .*\.o .*-lshared}}
// LAZY: {{ld.lld .*dash_l_shared_main\.o [^ ]*checks\.a --start-lib '<kairo-library>/\*\.o' --end-lib .*-lshared}}
// AHEAD: {{ld.lld .*dash_l_shared_main\.o [^ ]*checks\.a --start-lib '<kairo-library>/\*\.o' --end-lib [^ ]*libshared\.so}}
// ROOT: {{ld.lld .*[^b] '<kairo-library>/check_fail\.o' .*\.o .*-linroot}}
// PLAIN-NOT: check_fail
// PLAIN: {{<kairo-library>/\*\.o}}
// PLAIN-NOT: check_fail

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %S/inputs/dash_l_shared.k --shared -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %S/inputs/dash_l_checks.k -c --emit-scope=inputs -o %t.d/checks.o --cache-dir %t.d/c
// RUN: %kairo %S/inputs/dash_l_lib.k -c --emit-scope=inputs -o %t.d/handler.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/checks.a %t.d/checks.o
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_host.cc %t.d/checks.o -L %t.d -lshared 2>&1 | %FileCheck %s --check-prefix=OBJ
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_host.cc -L %t.d -lshared 2>&1 | %FileCheck %s --check-prefix=OBJ
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_host.cc %t.d/handler.o -L %t.d -lshared 2>&1 | %FileCheck %s --check-prefix=OBJ
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %s -L %t.d -lshared 2>&1 | %FileCheck %s --check-prefix=OBJ
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_main.c %t.d/checks.a -L %t.d -lshared 2>&1 | %FileCheck %s --check-prefix=LAZY --implicit-check-not=check_fail
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_main.c %t.d/checks.a %t.d/libshared.so 2>&1 | %FileCheck %s --check-prefix=AHEAD --implicit-check-not=check_fail
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_host.cc %t.d/checks.o 2>&1 | %FileCheck %s --check-prefix=PLAIN
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kcc '-###' %S/inputs/dash_l_shared_host.cc %t.d/checks.o -Wl,-soname,libshared.so 2>&1 | %FileCheck %s --check-prefix=PLAIN
// RUN: mkdir -p %t.d/root/usr/lib && cp %t.d/libshared.so %t.d/root/usr/lib/libinroot.so
// RUN: mkdir -p %t.d/res/lib/x86_64-unknown-linux-gnu && touch %t.d/res/lib/x86_64-unknown-linux-gnu/libclang_rt.builtins.a
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' --target=x86_64-linux-gnu %s --sysroot=%t.d/root -resource-dir=%t.d/res -nostartfiles -linroot 2>&1 | %FileCheck %s --check-prefix=ROOT
