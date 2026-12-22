import nodes::{
    Base,
    Leaf,
}

var leaf: Leaf = Leaf()

pub fn leaf_of(on: bool) -> *Leaf? {
    if on {
        return &leaf
    }

    return &null
}

pub fn kind(d: *Base?) -> i32 {
    return if d == &null => -1 else => d->k
}
