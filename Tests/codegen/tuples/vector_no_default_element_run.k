// A vector of tuples whose first element has no default constructor: the
// declaration with no initializer is the empty vector, so no element is ever
// default-built, and pushed tuples keep their values.

class M {
    pub var n: i32
    fn M(self, n: i32) {
        self.n = n
    }
}

fn main() -> i32 {
    var tv: [(M, i32)]
    tv.push((M(4), 5))
    tv.push((M(30), 1))
    if tv.size() != 2 {
        return 1
    }

    return tv[0].0.n + tv[0].1 + tv[1].0.n + tv[1].1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 40
