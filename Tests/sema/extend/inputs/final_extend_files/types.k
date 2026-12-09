pub interface Show { fn show(const self) -> i32 }
pub struct Point { pub var x: i32 = 4 }
final extend Point { pub fn len(const self) -> i32 { return self.x } }
pub struct Pair { pub var a: i32 = 1  pub var b: i32 = 2 }
extend Pair { pub fn sum(const self) -> i32 { return self.a + self.b } }
pub struct Pin { pub var a: i32 = 1  pub var b: i32 = 2 }

// Corpus for sema/extend/final_extend_files.k: the types; Point's final
// block sits beside it (line 3), Pair's plain one too (line 5); Pin has
// no block beside it.
