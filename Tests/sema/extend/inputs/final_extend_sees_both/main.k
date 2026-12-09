import lock::lock_id
import open::open_id
fn main() -> i32 { return lock_id() + open_id() }

// Corpus for sema/extend/final_extend_sees_both.k: imports both siblings.
