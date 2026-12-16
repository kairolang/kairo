// C++'s range `for` over Kairo records, through `#include "bag.k"`. A record
// with an iteration `op in` gives C++ `begin()` of each constness it
// declares, one `end()`, and `iterator` / `const_iterator`; `*it` is the
// element when `op in` yields its address, the value otherwise. A record
// with `c_ptr` and `size` gives C++ `data()`. Its own `begin` (Pair) is
// `_begin` to C++, so Kairo's calls of it still reach it. The host returns
// 60 + 6 + 30 + 7 + 100.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %S/inputs/range_for/host.cc -o %t.d/host.o
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %S/inputs/range_for/bag.k -o %t.d/bag.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/host.o %t.d/bag.o -o %t.d/main
// RUN: %t.d/main; test $? -eq 203
// RUN: env KAIRO_NO_CACHE=0 %kcc -E %S/inputs/range_for/host.cc -o %t.d/host.ii
// RUN: %FileCheck %s --input-file=%t.d/host.ii
// CHECK: struct __kairo_gen_end
// CHECK: class Bag {
// CHECK-SAME: using iterator = :: __kairo_gen_iter <
// CHECK-SAME: , true > begin ( ) noexcept ;
// CHECK-SAME: :: __kairo_gen_end end ( ) const noexcept
// CHECK-SAME: using const_iterator = :: __kairo_gen_iter <
// CHECK-SAME: , true > begin ( ) const noexcept ;
// CHECK-SAME: data ( ) const noexcept ;
// CHECK: class Words {
// CHECK-SAME: using const_iterator = :: __kairo_gen_iter <
// CHECK-SAME: , false > begin ( ) const noexcept ;
// CHECK: class Pair {
// CHECK-SAME: _begin ( ) noexcept ;
