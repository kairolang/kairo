import std::io::println
import types::{Point, Pair}
import lib::lib_id
import open::open_id
fn main() -> i32 {
    var p = Point()
    var q = Pair()
    println(f"{p.twice()} {q.sum()} {lib_id() + open_id()}")
    return 0
}

// Corpus for sema/extend/final_extend_sees_both.k: sees the plain blocks of
// lib.k and open.k and neither final block.
