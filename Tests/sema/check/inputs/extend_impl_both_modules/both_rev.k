import shape::{Point, Draw}
import mb::b_val
import ma::a_val
fn <T impl Draw> drawn(const t: T) -> i32 { return t.draw() }
fn main() -> i32 { return a_val() + b_val() + drawn(Point()) }

// Corpus for sema/check/extend_impl_both_modules.k: both.k with the imports
// in the other order; the checks there name line 5.
