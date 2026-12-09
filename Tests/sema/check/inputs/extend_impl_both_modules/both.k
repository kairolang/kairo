import shape::{Point, Draw}
import ma::a_val
import mb::b_val
fn <T impl Draw> drawn(const t: T) -> i32 { return t.draw() }
fn main() -> i32 { return a_val() + b_val() + drawn(Point()) }

// Corpus for sema/check/extend_impl_both_modules.k: sees both conformances,
// ma.k imported first; the checks there name line 5.
