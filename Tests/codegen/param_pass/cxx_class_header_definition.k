// A qualified definition of a function a C++ header declares takes the
// header's parameter passing: a `const T&` stays `const T&` whether the
// Kairo parameter says `const` or not, and a by-value `T` stays `T`. An
// `ffi "c++"` function the header does not declare keeps the written
// by-value form for a plain parameter and is `const T&` for a `const` one.

ffi "c++" import "bag.h"

fn lib::count(const b: Bag) -> i32 {
    return b.size()
}

fn lib::count_plain(b: Bag) -> i32 {
    return b.size() + 1
}

fn lib::by_value(b: Bag) -> i32 {
    return b.size() + 2
}

pub ffi "c++" fn ffi_plain(b: Bag) -> i32 {
    return b.size() + 3
}

pub ffi "c++" fn ffi_const(const b: Bag) -> i32 {
    return b.size() + 4
}

fn main() -> i32 {
    var b = Bag()
    b.n = 10
    // 10 + 11 + 12 + 13 + 14
    var header = lib::count(b) + lib::count_plain(b) + lib::by_value(b)
    return header + ffi_plain(b) + ffi_const(b)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --cxx-include %S/inputs/cxx_bag -c -o %t.o --cache-dir %t.d -w
// RUN: %nm -C %t.o | %FileCheck %s --check-prefix=SYM
// SYM-DAG: T lib::count(Bag const&)
// SYM-DAG: T lib::count_plain(Bag const&)
// SYM-DAG: T lib::by_value(Bag)
// SYM-DAG: T {{.*}}ffi_plain(Bag)
// SYM-DAG: T {{.*}}ffi_const(Bag const&)
// RUN: rm -f %t.exe
// RUN: %kairo %s --cxx-include %S/inputs/cxx_bag -o %t.exe --cache-dir %t.d -w
// RUN: %t.exe; test $? -eq 60
