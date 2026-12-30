// An `extend` block with no doc comment, no interface and only private members gets no section.
// This file is its own input library, under the name of a real module page.

/// Helpers.
pub struct Point {
    /// Across.
    pub var x: i32
}

extend f32 {
    priv fn hidden(self) -> bool { return true }
}

extend f64 {
    /// Twice the value.
    pub fn twice(self) -> f64 { return self + self }
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/std/io.mdx
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/docs/library/std/io.mdx
// CHECK: extend f64
// NONE-NOT: extend f32
