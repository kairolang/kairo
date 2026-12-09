import shape::{Point, Draw}
extend Point impl Draw { pub fn draw(const self) -> i32 { return 20 } }
pub fn b_val() -> i32 { var p = Point(); return p.draw() }

// Corpus for sema/check/extend_impl_both_modules.k: the other module's
// conformance (line 2), used by a direct call only.
