import types::Point
import lib::lib_id
final extend Point { pub fn len(const self) -> i32 { return self.x } }
fn main() -> i32 { return lib_id() }

// Corpus for sema/extend/final_extend_sees_both.k: closes Point (line 3)
// while it sees lib.k's plain extend.
