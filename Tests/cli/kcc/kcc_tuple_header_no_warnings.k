// A C++ file that includes a Kairo file with a public function that returns a tuple gets the tuple's record and the
// function that prints it, once for each number of elements, and no warning from them

// --- lit wiring ---
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d

// RUN: cd %S/inputs/tuple_text && %kcc -std=c++20 -Wall -Wextra host.cc -o %t.d/host20 2>&1 | %FileCheck %s --check-prefix=CXX20 --allow-empty
// RUN: %t.d/host20
// RUN: cd %S/inputs/tuple_text && %kcc -std=c++23 -Wall -Wextra -Werror host.cc -o %t.d/host23
// RUN: %t.d/host23

// At C++20 only a warning that comes from the tuple's text counts here
// CXX20-NOT: {{Tuple|__kairo|unused|misleading|shadow}}

// RUN: cd %S/inputs/tuple_text && %kairo tuples.k --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/tuples.hh
//         CHECK: struct Tuple2
// CHECK-COUNT-1: __kairo_fmt_fields(const Tuple2<
//     CHECK-NOT: __kairo_fmt_fields(const Tuple2<
