// A const function may not read the memory that a reference from another
// function names. A function that promised `const` or `@pure` and does so gets
// a warning and keeps the promise for its callers. It has no mark, nor has a
// function that promised nothing and does so, nor a caller of either in any
// file, so each call is made as it is written.

import self::inputs::unkept::given_read::*
import std::io::println

@no_inline
fn through_written(x: i32) const -> i32 {
    return written(x)
}

@no_inline
fn through_plain(x: i32) const -> i32 {
    return plain(x)
}

@no_inline
fn unpromised(x: i32) -> i32 {
    return written(x)
}

fn main() -> i32 {
    println(
        f"{written(1)} {plain(1)} {through_written(1)} {through_plain(1)} {unpromised(1)}",
    )

    set(9)
    println(
        f"{written(1)} {plain(1)} {through_written(1)} {through_plain(1)} {unpromised(1)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=SAYS --implicit-check-not="error [" --implicit-check-not="[SC200W]"
// SAYS: given_read.k:9:{{[0-9]+}}: warning [SC200W]: 'written' is const, so it cannot read through a reference another function gives{{.*}}; 'written' is not optimized as const
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(written|plain|through_written|through_plain|unpromised)}}("
// MARKS: ((const)) signed int {{([a-z_]+::)*}}kept(
// MARKS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      2 2 2 2 2
// CHECK-NEXT: 9 9 9 9 9
