// A member of a class template declared `auto*` returns the pointer type clang
// deduces from the specialization. The result must not stay typed `auto`.
// RUN: rm -f %t.exe
// RUN: { %kairo %s -I %S --type-check-only --print-sema 2>&1 || true; } | %FileCheck %s --check-prefix=SEMA
// RUN: %kairo %s -I %S -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT

ffi "c++" import "deduced_pointer_member_return.h"
import std::io

fn main() -> i32 {
    var v = make_view()
    var p = v.as_arr()
    var sum = 0
    for x in unsafe *p {
        sum += x
    }
    io::println(f"{sum}")
    return 0
}

// SEMA-NOT: p : auto
// SEMA-NOT: not iterable
// OUT: 6
