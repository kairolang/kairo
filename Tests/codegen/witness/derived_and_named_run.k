// One generic extension declares `impl Eq`, another of the same type `impl
// Hash`, which derives Eq: one Eq conformance, with the witness of the
// extension that names it. Two, each under its own extension's bounds, would
// leave the backend no way to choose.

extend <A impl Eq, B impl Eq> (A, B) impl Eq {
    pub fn op == (const self, const o: Self) -> bool {
        return self.0 == o.0 && self.1 == o.1
    }
}

extend <A impl Hash, B impl Hash> (A, B) impl Hash {
    pub fn hash(const self, @inout h: Hasher) {
        self.0.hash(&h)
        self.1.hash(&h)
    }
}

class <T> Key {
    pub var v: T

    fn Key(self, v: T) {
        self.v = v
    }
}

// the derived one first
extend <T impl Hash> Key<T> impl Hash {
    pub fn hash(const self, @inout h: Hasher) {
        self.v.hash(&h)
    }
}

extend <T impl Eq> Key<T> impl Eq {
    pub fn op == (const self, const o: Self) -> bool {
        return self.v == o.v
    }
}

// only Eq: no Hash on a float
fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

fn main() -> i32 {
    var v: [(i32, i32)] = [(1, 2), (3, 4)]
    var s: {(i32, i32)} = {(1, 2)}
    if !((3, 4) in v) || !((1, 2) in s) || (2, 1) in s {
        return 1
    }

    var k: {Key<i32>: i32}
    k[Key<i32>(7)] = 1
    if !(Key<i32>(7) in k) || Key<i32>(8) in k {
        return 2
    }

    return if (same(Key<f64>(1.5), Key<f64>(1.5))) => (0) else => 3
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
