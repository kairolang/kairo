// An `impl` inside a `requires` clause is a condition, not an `impl` block: the block or function keeps its whole
// clause, and a member heading that was published cut at that `impl` stays as an anchor. This file is its own input
// library, under the name of a real module page.

/// Marks.
pub interface Marker {
    /// Gives the mark.
    fn mark(self) -> i32
}

/// Box.
pub class <T> Box {
    /// Gets.
    pub fn get(self) -> i32 { return 1 }
}

extend <T> Box<T> requires T impl Copyable {
    /// Twice.
    pub fn twice(self) -> i32 { return 2 }
    pub fn plain(self) -> i32 { return 4 }
}

extend <T> Box<T> impl Marker requires T impl Copyable || T impl Drop {
    fn mark(self) -> i32 { return 3 }
}

/// Either.
pub fn <T> either(x: T) requires T impl Copyable || T impl Drop {}

@unavailable("no console here")
pub fn <T> gone(x: T) requires T impl Copyable

@unavailable("no console here")
pub fn <T> gone_either(x: T) requires T impl Copyable || T impl Drop

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs --allow-undocumented
// RUN: %FileCheck %s --implicit-check-not='## `extend' < %t.d/docs/library/std/io.mdx
// CHECK: ## `Box`
// CHECK: Implements `Marker` (`mark`), requires `T impl Copyable || T impl Drop`.
// CHECK: extend <T> Box<T> requires T impl Copyable
// CHECK: <span id="boxt-requires-ttwice" />
// CHECK: ### `Box<T> requires T impl Copyable.twice`
// CHECK: <span id="boxt-requires-tplain" /> `fn plain(self) -> i32`
// CHECK: fn <T> either(x: T) requires T impl Copyable || T impl Drop
// CHECK: `fn <T> gone(x: T) requires T impl Copyable` Unavailable: no console here.
// CHECK: `fn <T> gone_either(x: T) requires T impl Copyable || T impl Drop` Unavailable: no console here.
