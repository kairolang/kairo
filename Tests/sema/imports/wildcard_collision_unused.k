// Two wildcard imports that bring the same names, none of them used where
// they collide: no error and no warning. A declaration of the file shadows
// both imports, the modules of one name merge, the functions of one name
// form one overload set, and one entity reached along two paths (wc.k
// re-exports wa.k) is one entity.

import wa::*
import wb::*
import wc::*

class C { var z: i32 = 40 }

fn main() -> i32 {
    var c = C()
    return c.z + Mod::one() + Mod::two() + f(1) - 10 + f(true) - 20
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/wildcard_collision --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: error
// QUIET-NOT: warning
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/wildcard_collision -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 43
