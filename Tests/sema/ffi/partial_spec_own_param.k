// A member of a C++ partial specialization whose arguments name the
// specialization's own parameters (`Box<Elem[N]>`) imports, and its
// instances are usable. Its qualified name is printed without
// FullyQualifiedName: under it, clang qualifies `N` through the
// specialization that owns it, whose arguments name `N` again.

ffi "c++" import "partial_spec_own_param.h"

import std::io

fn main() -> i32 {
    io::println(
        f"{use_box()} {use_held()} {use_in()} {use_pair()} {use_tmpl()}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 9 30 200 5000 10000
