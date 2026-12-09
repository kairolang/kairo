import types::Pair
extend Pair { pub fn sum(const self) -> i32 { return self.a + self.b } }
pub fn open_id() -> i32 { return 3 }

// Corpus for sema/extend/final_extend_sees_both.k: a sibling of lock.k that
// extends Pair (line 2) and does not see lock.k.
