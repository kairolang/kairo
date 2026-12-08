import std::io::println
import types::Pair
final extend Pair { pub fn neg(const self) -> i32 { return -self.a } }
fn main() -> i32 {
    var q = Pair()
    println(f"{q.sum()} {q.neg()}")
    return 0
}

// Corpus for sema/extend/final_extend_files.k: a final block over a type
// whose own file already extends it (types.k line 5). Only blocks in a file
// that sees the final block are judged, and types.k does not see this one.
