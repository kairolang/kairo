// `null as *Animal?` names a nullable pointer (`*T?` is `(*T)?`, nullables.mdx,
// Pointers and nullability), so the cast gives that type's null. The compile
// does not end in an internal compiler error.
//
//

class Animal { pub virtual fn name(self) -> i32 { return 1 } pub fn Animal(self) { } }

fn main() -> i32 {
    var *a? = null as *Animal?
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not='internal compiler error'
