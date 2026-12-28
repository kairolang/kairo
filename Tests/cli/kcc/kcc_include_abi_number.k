// A C++ object that includes a .k is laid out by the Kairo compiler's rules,
// so it holds the Kairo ABI number as a .k's object does: one record, however
// many .k files it includes. kld compares it.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, clang, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -c %S/inputs/include_abi/host.cc -I %S/inputs/include_abi -o %t.d/host.o
// RUN: %kcc -c %S/inputs/include_abi/one.k -o %t.d/one.o
// RUN: %kcc -c %S/inputs/include_abi/two.k -o %t.d/two.o
// RUN: python3 %S/../driver/inputs/abi_records.py %t.d/host.o %t.d/one.o | %FileCheck %s
// CHECK: host.o: allocator records 0, number records 1 [[N:\[[1-9][0-9]*\]]], facts [2],
// CHECK-NEXT: one.o: allocator records 1, number records 1 [[N]], facts [5],

// RUN: %kcc %t.d/host.o %t.d/one.o %t.d/two.o -o %t.d/app
// RUN: %t.d/app; test $? -eq 3

// Beside an object built for another ABI.
// RUN: %clangxx -x c -c %S/../driver/inputs/abi_number.c -DNUMBER=255 -DFN=new_fn -o %t.d/new.o
// RUN: { %kcc %t.d/host.o %t.d/new.o %t.d/one.o %t.d/two.o -o %t.d/bad 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: host.o was built for Kairo ABI {{[0-9]+}}, but {{[^ ]*}}new.o for Kairo ABI 255; rebuild {{[^ ]*}}host.o with the compiler that built {{[^ ]*}}new.o
// RUN: test ! -e %t.d/bad

// A C++ object that includes none has no record.
// RUN: %kcc -c %S/inputs/pure_cxx_link/pure.cc -o %t.d/pure.o
// RUN: python3 %S/../driver/inputs/abi_records.py %t.d/pure.o | %FileCheck %s --check-prefix=PURE
// PURE: pure.o: allocator records 0, number records 0 []
