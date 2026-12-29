// The crash handler of a static library that is compiled with debug information
// and lies between two C objects is found, by a Kairo program and by kcc's link
// of a C one

ffi "c" fn lib_at(i: usize) -> i32
ffi "c" fn lib_check(i: usize) -> i32

fn main() -> i32 {
    return lib_at(5)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, llvm-ar
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/lib
// RUN: echo 'int before(int x) { return x; }' > %t.d/before.c
// RUN: echo 'int after(int x) { return x; }' > %t.d/after.c
// RUN: %kcc -g -c %t.d/before.c -o %t.d/before.o
// RUN: %kcc -g -c %t.d/after.c -o %t.d/after.o
// RUN: %kairo %S/inputs/dash_l_lib.k -g -c --emit-scope=inputs -o %t.d/lib.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libchecks.a %t.d/before.o %t.d/lib.o %t.d/after.o
// RUN: %kairo %s -L %t.d/lib -l checks -o %t.d/k.exe --cache-dir %t.d/c
// RUN: { %t.d/k.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 %kcc -g %S/inputs/dash_l_main.c -L %t.d/lib -lchecks -o %t.d/c.exe
// RUN: %t.d/c.exe 1
// RUN: { %t.d/c.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: handler: index 5 is out of bounds for length 3
// CHECK-NEXT: status 7
