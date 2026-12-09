import std::io::println
import types::{Point, Pair, Pin}
import mid::mid_id
extend Pin { pub fn prod(const self) -> i32 { return self.a * self.b } }
fn main() -> i32 {
    var p = Point()
    var q = Pair()
    var r = Pin()
    println(f"{p.len()} {q.sum()} {r.prod()} {mid_id()}")
    return 0
}

// Corpus for sema/extend/final_extend_files.k: lock.k is in the build
// through mid.k but not seen here, so the extend at line 4 stands.
