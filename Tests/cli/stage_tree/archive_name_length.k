// Windows refuses a path of 260 characters unless long paths are switched on, so no
// name in a release archive is longer than 185. A runtimes recipe table that serves
// many targets has a short key, two such tables have different ones, and each target
// still names its own table. The packager refuses a longer name in either format

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/inputs/archive_name_length/run.py %S/../../../Scripts %t | %FileCheck %s
// CHECK: key glibc-15-{{[0-9a-f]+$}}
// CHECK-NEXT: key glibc-16-{{[0-9a-f]+$}}
// CHECK-NEXT: key mingw-x32+x86_64{{$}}
// CHECK-NEXT: key musl-17-{{[0-9a-f]+$}}
// CHECK-NEXT: recipes archived
// CHECK-NEXT: archived 185
// CHECK-NEXT: FAIL: names-189.zip: 4 names of more than 185 characters
// CHECK-NEXT: {{^ +}}189 names-189/nnn
// CHECK-NEXT: {{^ +}}188 names-189/nnn
// CHECK-NEXT: {{^ +}}187 names-189/nnn
// CHECK-NEXT: refused 189
// CHECK-NEXT: archived 185
// CHECK-NEXT: FAIL: names-189.tar.xz: 4 names of more than 185 characters
// CHECK: refused 189
