// Two files share a header set but not their ffi imports: f1 imports a.h,
// f2 imports b.h, which undefines and redefines a.h's MODE, and both import
// c.h, whose MODE_PLUS reads MODE. Each file reads a name, nested names
// included, from the newest directive in its own headers, in both header
// set modes. In the shared mode f1's MODE is also redefined by b.h after the
// definition f1 reads, which f1 is warned about at each use; per list, f1's
// set never parses b.h. Both programs exit 2122 % 256: f1 reads MODE 1 and
// MODE_PLUS 11, f2 reads 2 and 12.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.shared %t.list
// RUN: cd %S/inputs/views_a && { %kairo main.k -o %t.shared 2>&1 || true; } | %FileCheck %s --check-prefix=SHARED --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.shared; test $? -eq 74
// RUN: cd %S/inputs/views_a && { %kairo main.k -o %t.list -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --check-prefix=LIST --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.list; test $? -eq 74
// SHARED: f1.k:4:34: warning [R001W]: 'MODE' is redefined in 'b.h', which this file does not import; using the definition in 'a.h'
// SHARED-NEXT: b.h:3:9: note [R001N]: 'MODE' is redefined here
// SHARED-NEXT: a.h:2:9: note [R001N]: the definition used
// SHARED-NEXT: f1.k:5:34: warning [R001W]: 'MODE' is redefined in 'b.h', which this file does not import; using the definition in 'a.h'
// SHARED-NEXT: b.h:3:9: note [R001N]: 'MODE' is redefined here
// SHARED-NEXT: a.h:2:9: note [R001N]: the definition used
// LIST-NOT: R001W
