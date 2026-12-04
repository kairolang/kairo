// odr_lib.k imports odr.hpp; this file imports only odr_lib. The header's
// definitions are in odr_lib's object alone: a call here, and odr_lib's
// inline body compiled here, reference them.

import odr_lib

fn main() -> i32 {
    return odr_lib::odr_sum(1, 1) + odr_lib::odr_from_base(0)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe; test $? -eq 42
