// One C header, reached as "c" in one file and as "c++" in another, gives its
// function pointers one type.

import self::as_c
import self::as_cxx

fn tw(x: i32) -> i32 {
    return 2 * x
}

fn main() -> i32 {
    var f = as_c::keep_as_c(as_cxx::keep_as_cxx(tw))
    return as_c::use_as_c(f) + as_cxx::use_as_cxx(f)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe; test $? -eq 12
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe; test $? -eq 12
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe; test $? -eq 12
