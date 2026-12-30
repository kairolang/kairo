// Imported by main.k: imports ring_b, which imports it back.
import self::ring_b::ring_built

pub class Bag {
    pub var s: [i32;]

    pub fn Bag(self, s: [i32;]) {
        self.s = s
    }

    pub fn put(self, s: [i32;]) {
        self.s = s
    }
}

pub fn make_vec() -> [i32] {
    return [1, 2, 3]
}

pub fn ring_size() -> usize {
    return ring_built()
}
