import shape::{Point, Draw}
extend Point impl Draw { pub fn draw(const self) -> i32 { return 10 } }
extend Point impl Draw { pub fn draw(const self) -> i32 { return 20 } }
fn main() -> i32 { return 0 }

// Corpus for sema/check/extend_impl_each_module.k: the checks there name
// lines 2 and 3 of this file; keep this comment below the code.
