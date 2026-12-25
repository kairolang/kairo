// A function that promises nothing may build a value whose constructor stops
// the program. It has no mark, so the call is made though nothing uses its
// value.

import self::inputs::unkept::constructor_crash
import std::io::println

@no_inline
fn builds() -> i32 {
    return constructor_crash::plain()
}

fn main() -> i32 {
    builds()
    println("alive")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="error [" --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(plain|builds)}}("
// MARKS: ((pure)) signed int {{([a-z_]+::)*}}kept(
// MARKS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: { %t.exe 2>&1; echo "exit $?"; } | %FileCheck %s --implicit-check-not=alive
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: { %t.o2.exe 2>&1; echo "exit $?"; } | %FileCheck %s --implicit-check-not=alive
// CHECK: stopped
// CHECK: exit {{[1-9]}}
