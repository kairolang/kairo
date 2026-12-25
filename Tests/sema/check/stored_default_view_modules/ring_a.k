// Imported by main.k: imports ring_b, which imports it back.
import self::ring_b::{ring_built}

pub fn text() -> string {
    var n = 2
    return f" ring {n} "
}

pub class Ring {
    pub var s: string

    pub fn Ring(self, s: string = text().trim()) {
        self.s = s
    }
}

pub fn ring_size() -> usize {
    return ring_built()
}
