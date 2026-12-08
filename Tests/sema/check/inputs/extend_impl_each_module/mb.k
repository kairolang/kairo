import shape::{Point, Draw}
extend Point impl Draw { pub fn draw(const self) -> i32 { return 20 } }
fn <T impl Draw> via(const t: T) -> i32 { return t.draw() }
pub fn b_val() -> i32 { return via(Point()) }

// Corpus for sema/check/extend_impl_each_module.k: the other module's conformance.
