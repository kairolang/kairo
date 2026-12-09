import types::Pin
final extend Pin { pub fn diff(const self) -> i32 { return self.b - self.a } }
pub fn lock_id() -> i32 { return 7 }

// Corpus for sema/extend/final_extend_files.k: another module's final block
// on Pin (line 2).
