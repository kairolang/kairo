import facts::{
    kind,
    leaf_of,
}
import nodes::Base
import std::io::println

fn up(on: bool) -> *Base? {
    return leaf_of(on)
}

fn main() -> i32 {
    var *p?         = leaf_of(true)
    var both        = p != &null && kind(p) == 7
    var b:   *Base? = leaf_of(true)
    println(
        f"{kind(p)} {kind(leaf_of(false))} {both} {kind(b)} {kind(up(true))} {kind(up(false))}",
    )

    return 0
}
