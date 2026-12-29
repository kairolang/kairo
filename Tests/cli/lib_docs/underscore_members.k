// A member whose name ends in exactly one underscore is public only so the library and the
// compiler can reach it, and has no entry. Two underscores, and names outside a type, are listed.
// This file is its own input library, under the name of a real module page.

/// A point.
pub struct Point {
    /// Shown.
    pub var across: i32
    /// Hidden.
    pub var cache_: i32
    /// Hidden.
    pub fn grow_(self) {}
    /// Shown.
    pub fn twice__(self) {}
}

/// Shown.
pub fn free_() {}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/std/io.mdx
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/docs/library/std/io.mdx
// CHECK-DAG: ##{{.*}}`Point.across`
// CHECK-DAG: ##{{.*}}`Point.twice__`
// CHECK-DAG: ##{{.*}}`free_`
// NONE-NOT: cache_
// NONE-NOT: grow_
