// F256 and F512 named only in a comment, and F8E4M3 only in a string.

import kinds::*

fn main() -> i32 {
    var k = Kind::F512
    var h = Holder()
    var s = "F8E4M3"
    return h.F256
}

// --- lit wiring -----------------------------------------------------------
// The wide float class files are imported only into a file that names a
// class: a member spelled like one (after `::` or `.`), a comment and a
// string do not count, so the file has the builtin root's prelude import
// and no other. (kinds.k declares the members; a declaration spelled like
// a class counts, which only costs the load.) wide_float_lazy.k has a
// program with no such name at all.
// RUN: cd %S/inputs/wide_float_own && { %kairo %s -I . --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: -- overlays:
// CHECK-NEXT: fid 0: {{[0-9]+}} overlay key(s)
// CHECK-NEXT: <prelude> import builtin::* (src=fid
// CHECK-NOT: <prelude>
// CHECK: fid 1: {{[0-9]+}} overlay key(s)
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/wide_float_own && %kairo %s -I . -o %t.exe
// RUN: %t.exe; test $? -eq 3
