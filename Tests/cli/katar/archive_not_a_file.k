// An archive argument that is no regular file is one ktextract cannot open: a
// directory opens as a stream and has no size.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/folder
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { %t.d/ktextract %t.d/folder %t.d/dest 2>&1; echo "exit $?"; } | %FileCheck %s
// CHECK: Error: cannot open '{{.*}}folder'
// CHECK-NEXT: exit 1
