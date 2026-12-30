// A program with a Kairo `main` ends each of its crashes in its own runtime,
// also when it links a shared library that has a crash handler: a `crash!`, an
// index out of bounds, and the library's own failed check, whose functions the
// program has too. Whether `-l`, a path or a raw linker word names the library
// changes nothing, nor does linking the program in a step of its own, nor an
// archive with a copy of those functions, one that nothing takes or one linked
// whole. Nor does it when only LIBRARY_PATH leads to the library, or a linker
// script or a file of linker words names it.

ffi "c" import "stdlib.h"

ffi "c" fn shared_at(i: usize) -> i32

fn main() -> i32 {
    var n = unsafe atoi(getenv("CASE"))
    if n == 1 {
        crash!("own")
    }

    if n == 2 {
        return shared_at(5)
    }

    var a: [i32; 3] = [1, 2, 3]
    return a[(n + 9) as usize]
}

// CHECK-NOT: handler:
// CHECK: index 9 is out of bounds for length 3
// CHECK: status 134
// CHECK: own
// CHECK: status 134
// CHECK: index 5 is out of bounds for length 3
// CHECK: status 134
// CHECK-NOT: handler:

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{runs} = { for c in 0 1 2; do CASE=$c %t.d/app; echo "status $?"; done; } 2>&1
// RUN: %kairo %S/inputs/dash_l_shared.k --shared -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %s -L %t.d -l shared --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/app && %kairo %s %t.d/libshared.so --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/app && %kairo %s --linker-arg=%t.d/libshared.so --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: %{runs} | %FileCheck %s
// RUN: %kairo %s -c --emit-scope=inputs -o %t.d/main.o --cache-dir %t.d/c
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kcc %t.d/main.o -L %t.d -lshared -Wl,-rpath,%t.d -o %t.d/app
// RUN: %{runs} | %FileCheck %s
// RUN: %kcc -c %S/../../../Lib/rt/check_fail.c -o %t.d/check_fail.o
// RUN: %llvm-ar rcs %t.d/copy.a %t.d/check_fail.o
// RUN: printf 'ffi "c" fn shared_at(i: usize) -> i32\nfn main() -> i32 {\n    return unsafe (shared_at(5))\n}\n' > %t.d/plain.k
// RUN: rm %t.d/app && %kairo %t.d/plain.k %t.d/libshared.so %t.d/copy.a --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: cp %t.d/copy.a %t.d/libcopy.a
// RUN: rm %t.d/app && %kairo %t.d/plain.k %t.d/libshared.so -L %t.d --linker-arg=--whole-archive --linker-arg=-lcopy --linker-arg=--no-whole-archive --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: rm %t.d/app && %kairo %t.d/plain.k %t.d/libshared.so --linker-arg=%t.d/copy.a --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: mkdir %t.d/host && cp %t.d/libshared.so %t.d/host/libinstalled.so
// RUN: rm %t.d/app && env LIBRARY_PATH=%t.d/host %kairo %t.d/plain.k -l installed --linker-arg=-rpath --linker-arg=%t.d/host -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: rm %t.d/app && env LIBRARY_PATH=%t.d/host %kairo %t.d/plain.k --linker-arg=-linstalled --linker-arg=-rpath --linker-arg=%t.d/host -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: echo 'INPUT(%t.d/libshared.so)' > %t.d/host/libscript.so
// RUN: rm %t.d/app && %kairo %t.d/plain.k -L %t.d/host -l script --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// RUN: echo '%t.d/libshared.so' > %t.d/words
// RUN: rm %t.d/app && %kairo %t.d/plain.k --linker-arg=@%t.d/words --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app --cache-dir %t.d/c
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=COPY --implicit-check-not=handler:
// COPY: index 5 is out of bounds for length 3
// COPY: status 134
