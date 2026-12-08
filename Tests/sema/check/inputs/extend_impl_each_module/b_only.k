import std::io::println
import shape::{Point, Draw}
import mb::b_val
fn <T impl Draw> drawn(const t: T) -> i32 { return t.draw() }
fn main() -> i32 {
    var p = Point()
    println(f"{b_val()} {drawn(p)} {p.draw()}")
    return 0
}

// Corpus for sema/check/extend_impl_each_module.k: sees mb.k's conformance only.
