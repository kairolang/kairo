// A header's parse ends at the error limit: of very many errors the first are
// reported, each at its place in the header, and no more are counted. The
// header is one of a list, which another file's list shares a parse with. With
// no limit every error counts

// --- lit wiring ---
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -c "print('\n'.join('no_such_type x%d;' % i for i in range(20000)))" > %t.d/many.h
// RUN: { echo 'ffi "c++" import "vector"'; echo 'ffi "c++" import "many.h"'; echo 'pub fn f() -> i32 = 0'; } > %t.d/uses_many.k
// RUN: { echo 'ffi "c++" import "map"'; echo 'import self::uses_many'; echo 'fn main() -> i32 = uses_many::f()'; } > %t.d/m.k
// RUN: { timeout 60 %kairo %t.d/m.k --type-check-only -v 2>&1; echo "exit $?"; } | %FileCheck %s
// CHECK: many.h:1:1: error [CL001E]: unknown type name 'no_such_type'
// CHECK: many.h:2:1: error [CL001E]: unknown type name 'no_such_type'
// CHECK: too many errors emitted
// CHECK: compilation: {{.*}} {{[0-9][0-9]}} error(s)
// CHECK: exit 1{{$}}

// RUN: { timeout 60 %kairo %t.d/m.k --type-check-only -v --cmax-errors=0 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=ALL
// ALL: many.h:20000:1: error [CL001E]: unknown type name 'no_such_type'
// ALL: compilation: {{.*}} {{20[0-9][0-9][0-9]}} error(s)
// ALL: exit 1{{$}}
