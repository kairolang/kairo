import types::{Point, Pair, Show}
import lock::lock_id
extend Point { pub fn twice(const self) -> i32 { return self.x * 2 } }
extend Point impl Show { pub fn show(const self) -> i32 { return self.x } }
extend Pair { pub fn prod(const self) -> i32 { return self.a * self.b } }
fn main() -> i32 { return lock_id() }

// Corpus for sema/extend/final_extend_files.k: sees both final blocks; the
// checks there name lines 3, 4 and 5.
