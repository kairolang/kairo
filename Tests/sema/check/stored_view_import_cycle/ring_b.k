// Imported by ring_a.k, which it imports back.
import self::ring_a::{
    Bag,
    make_vec,
}

pub fn ring_built() -> usize {
    var b = Bag(make_vec())
    b.put(make_vec())
    return b.s.size()
}
