// An imported module whose alias never resolved is an error in that module,
// and the importer's own uses of the alias carry no second error. The
// importer is not lowered over them, since an f-string over a member of
// such a local stays poisoned and no lowering can render it. The run fails
// with the import's error and exit status 1, under --type-check-only and a
// full compile alike.

import bad

fn main() -> i32 {
    var t: bad::Alias
    const s = f"field is {t.sec}"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s --type-check-only -I %S 2>&1; echo "exit=$?"; } | %FileCheck %s
// RUN: { %kairo %s -I %S -o %t.exe 2>&1; echo "exit=$?"; } | %FileCheck %s
// CHECK: bad.k:1:18: error [R021E]: unknown type name 'Nope'
// CHECK-NOT: Internal Compiler Error
// CHECK: exit=1
