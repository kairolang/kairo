import lock::lock_id
pub fn mid_id() -> i32 { return lock_id() }

// Corpus for sema/extend/final_extend_files.k: imports lock.k without
// re-exporting it, so a file importing mid.k has lock.k in its build but
// does not see lock.k's final block.
