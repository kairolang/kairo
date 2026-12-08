import shape::{Point, Draw}
extend Point impl Draw { pub fn draw(const self) -> i32 { return 10 } }
fn <T impl Draw> via(const t: T) -> i32 { return t.draw() }
pub fn a_val() -> i32 { return via(Point()) }

// Corpus for sema/check/extend_impl_each_module.k: one module's conformance.
