import std::io::println
import shape::{Point, Draw}
import ma::a_val
fn <T impl Draw> drawn(const t: T) -> i32 { return t.draw() }
fn main() -> i32 {
    println(f"{a_val()} {drawn(Point())}")
    return 0
}

// Corpus for sema/check/extend_impl_both_modules.k: sees ma.k's
// conformance only.
