// One section per type: its `extend` blocks stand inside it, an `impl` block as an "Implements" line, the type
// with the most public methods comes first and its contents row names them, and the anchor of a block's own
// heading stays. This file is its own input library, under the name of a real module page.

/// Small.
pub class Small {
    /// One.
    pub fn one(self) -> i32 { return 1 }
}

/// Big.
pub class Big {
    /// Two.
    pub fn two(self) -> i32 { return 2 }
}

/// Marks.
pub interface Marker {
    /// Gives the mark.
    fn mark(self) -> i32
}

extend Big impl Marker {
    fn mark(self) -> i32 { return 3 }
}

extend Big {
    /// Four.
    pub fn four(self) -> i32 { return 4 }
    /// Five.
    pub fn five(self) -> i32 { return 5 }
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s --implicit-check-not='## `extend' < %t.d/docs/library/std/io.mdx
// CHECK: ## Contents
// CHECK: | [`Big`](#big) | `two`, `four`, `five` |
// CHECK-NEXT: | [`Small`](#small) | Small. |
// CHECK: ## `Big`
// CHECK: <span id="extend-big-impl-marker" />
// CHECK: Implements `Marker` (`mark`).
// CHECK: ### `Big.two`
// CHECK: ### `Big.four`
// CHECK: ## `Small`
