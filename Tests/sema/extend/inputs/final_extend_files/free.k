import std::io::println
import types::{Point, Pair}
import mid::mid_id
extend Pair { pub fn prod(const self) -> i32 { return self.a * self.b } }
fn main() -> i32 {
    var p = Point()
    var q = Pair()
    println(f"{p.len()} {q.sum()} {q.prod()} {mid_id()}")
    return 0
}

// Corpus for sema/extend/final_extend_files.k: lock.k is in the build
// through mid.k but not seen here, so the extend at line 4 stands.
