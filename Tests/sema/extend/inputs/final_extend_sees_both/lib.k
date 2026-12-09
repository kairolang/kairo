import types::Point
extend Point { pub fn twice(const self) -> i32 { return self.x * 2 } }
pub fn lib_id() -> i32 { return 1 }

// Corpus for sema/extend/final_extend_sees_both.k: a library's plain extend
// of Point (line 2), written before any final block exists.
