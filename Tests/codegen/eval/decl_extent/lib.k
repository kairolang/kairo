// Imported by use.k (EVAL.md §11): a record whose field types C++ computes
// from eval fns, and the header that carries it. `twice` reads a nullable,
// which Sema does not compute: its calls stay calls.
pub eval fn twice(x: usize) -> usize { var m: usize? = x * 2  return m ?? 0 }

pub class Table {
    pub var rows: [i32; twice(2)]
    fn Table(self) { }
    pub fn last(const self) -> i32 { return self.rows[twice(2) - 1] }
}
