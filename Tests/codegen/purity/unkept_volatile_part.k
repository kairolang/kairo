// A read of a part of a volatile object is a read of volatile memory, as is
// one of a volatile parameter and one through a pointer to a volatile. A
// function that promised `const` or `@pure` and does so gets a warning and
// keeps the promise for its callers. It has no mark, nor has a function that
// promised nothing and does so, nor a caller of either in any file, so each
// call is made as it is written.

import self::inputs::unkept::volatile_part::*
import std::io::println

@pure
@no_inline
fn through_written(d: *Dev) -> i32 {
    return written(d)
}

@pure
@no_inline
fn through_plain(d: *Dev) -> i32 {
    return plain(d)
}

@no_inline
fn unpromised(d: *Dev) -> i32 {
    return written(d)
}

fn main() -> i32 {
    var d                = Dev { regs: Regs { st: 5 } }
    var r: volatile Regs = Regs { st: 6 }
    written(&d)
    written(&d)
    plain(&d)
    plain(&d)
    through_written(&d)
    through_plain(&d)
    unpromised(&d)
    println(
        f"{written(&d)} {plain(&d)} {of_a_parameter(4)} {behind_a_pointer(&r)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=SAYS --implicit-check-not="error [" --implicit-check-not="[SC200W]"
// SAYS: volatile_part.k:8:{{[0-9]+}}: warning [SC200W]: 'written' is @pure, so it cannot read the volatile field 'regs'{{.*}}; 'written' is not optimized as @pure
// SAYS: volatile_part.k:14:{{[0-9]+}}: warning [SC200W]: 'of_a_parameter' is @pure, so it cannot read the volatile 'x'{{.*}}; 'of_a_parameter' is not optimized as @pure
// SAYS: volatile_part.k:20:{{[0-9]+}}: warning [SC200W]: 'behind_a_pointer' is @pure, so it cannot read volatile memory through a pointer{{.*}}; 'behind_a_pointer' is not optimized as @pure
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(written|of_a_parameter|behind_a_pointer|plain|through_written|through_plain|unpromised)}}("
// MARKS: ((pure)) signed int {{([a-z_]+::)*}}kept(
// MARKS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: 5 5 4 6
