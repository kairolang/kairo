import types::Pair
final extend Pair { pub fn diff(const self) -> i32 { return self.b - self.a } }
pub fn lock_id() -> i32 { return 2 }

// Corpus for sema/extend/final_extend_sees_both.k: closes Pair (line 2).
