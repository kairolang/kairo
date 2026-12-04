// Two Kairo files of one program import C headers that parse alone but not
// together: a.h declares `int f(int)` and `typedef int T`, b.h `long f(int)`
// and `typedef long T`. Every object of the program is compiled against the
// program's headers as one parse, so the clash is an error at type check,
// reported once, whichever way the headers were parsed for Sema: the shared
// parse that fails and falls back to one parse per list (main.k), a guarded
// import that keeps its own parse (guarded_main.k), and one parse per list
// (-fno-shared-header-set). A full build reports it once, not once per
// object. Headers that do not clash (ok_main.k) type-check, build and run
// with one parse per list.
// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.e %t.f %t.ok.exe
// RUN: { %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/main.k --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/guarded_main.k --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: {{[ab]}}.h:2:{{[56]}}: error [CL001E]: conflicting types for 'f'
// CHECK-NEXT: {{[ab]}}.h:2:{{[56]}}: note [I900N]: previous declaration is here
// CHECK-NOT: error
// CHECK: {{[ab]}}.h:3:{{1[34]}}: error [CL001E]: typedef redefinition with different types
// CHECK-NEXT: {{[ab]}}.h:3:{{1[34]}}: note [I900N]: previous definition is here
// CHECK-NOT: error
// RUN: { %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/main.k -o %t.d.exe --cache-dir %t.d 2>&1 || true; } | grep -c 'error \[CL001E\]' | %FileCheck %s --check-prefix=COUNT
// RUN: { %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/main.k -o %t.e.exe --cache-dir %t.e -fno-shared-header-set 2>&1 || true; } | grep -c 'error \[CL001E\]' | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^2$}}
// RUN: %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/ok_main.k --type-check-only -fno-shared-header-set 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// RUN: %kairo -I %S/inputs/header_view_clash %S/inputs/header_view_clash/ok_main.k -o %t.ok.exe -fno-shared-header-set --cache-dir %t.f
// RUN: %t.ok.exe; test $? -eq 9
