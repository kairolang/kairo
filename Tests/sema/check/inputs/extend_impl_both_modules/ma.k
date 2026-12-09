import shape::{Point, Draw}
extend Point impl Draw { pub fn draw(const self) -> i32 { return 10 } }
pub fn a_val() -> i32 { var p = Point(); return p.draw() }

// Corpus for sema/check/extend_impl_both_modules.k: one module's
// conformance (line 2), used by a direct call only.
