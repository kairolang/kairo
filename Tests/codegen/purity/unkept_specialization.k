// A call names a generic function that is @pure, and a specialization that
// promises nothing answers it. A function that promised `const` or `@pure` and
// does so gets a warning and keeps the promise for its callers. It has no
// mark, nor has a function that promised nothing and does so, nor a caller of
// either in any file, so each call is made as it is written.

import self::inputs::unkept::specialization::*
import std::io::println

@pure
@no_inline
fn through_written() -> i32 {
    return written()
}

@pure
@no_inline
fn through_plain() -> i32 {
    return plain()
}

@no_inline
fn unpromised() -> i32 {
    return written()
}

fn main() -> i32 {
    written()
    written()
    plain()
    plain()
    through_written()
    through_plain()
    unpromised()
    println(f"{count()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=SAYS --implicit-check-not="error [" --implicit-check-not="[SC200W]"
// SAYS: specialization.k:20:{{[0-9]+}}: warning [SC200W]: 'written' is @pure, so it cannot call 'pick'{{.*}}; 'written' is not optimized as @pure
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(written|plain|through_written|through_plain|unpromised)}}("
// MARKS: ((pure)) signed int {{([a-z_]+::)*}}kept(
// MARKS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: 7
