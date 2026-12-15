// `offsetof` of a C++ class with no standard layout is the program's own
// question, and clang's C533W about it is reported where the program asks:
// in its Kairo source, through a macro, and in its header's template. The
// message names the class as C++ does.

ffi "c++" import "./inputs/non_standard_layout.h"

macro off!(f) { offsetof Odd.f }

fn main() -> i32 {
    var a = offsetof Odd.b
    var b = off!(c)
    if a != 4 || b != 8 {
        return 1
    }

    return if Own<i32>::off() == 8 => 0 else => 2
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d > %t.out 2>&1
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [" --implicit-check-not=typeof
// RUN: %t.exe
// CHECK-DAG: non_standard_layout_warns.k:11:13: warning [C533W]: 'offsetof' on non-standard-layout type '::Odd'{{$}}
// CHECK-DAG: non_standard_layout_warns.k:12:13: warning [C533W]: 'offsetof' on non-standard-layout type '::Odd'{{$}}
// CHECK-DAG: non_standard_layout.h:{{[0-9]+}}:{{[0-9]+}}: warning [C533W]: 'offsetof' on non-standard-layout type 'Own<int>'
// an error where the program asks for one
// RUN: rm -rf %t.d
// RUN: { %kairo -E C533 %s -o %t2.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DENY
// DENY: non_standard_layout_warns.k:11:13: error [C533E]: 'offsetof' on non-standard-layout type '::Odd'
