// The braces of main.k: the generic body, and the same on the concrete type.

import Lb::Rec::{
    Alone,
    Pair,
}

pub fn alone(n: i32, b: bool) -> Alone {
    return Alone { k: n + (if b => 2 else => 3) }
}

pub fn <T> build(t: T, n: i32, b: bool) -> Pair<T> {
    return Pair<T> { v: t, k: n + (if b => 2 else => 3) }
}
