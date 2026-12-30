// Imported by ring_a.k, which it imports back.
import self::ring_a::{Ring}

pub fn ring_built() -> usize {
    var r = Ring()
    return r.s.size()
}
