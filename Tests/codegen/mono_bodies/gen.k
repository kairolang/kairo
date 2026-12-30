pub struct <E> Wrap { pub var item: E }
pub fn <V> leaf(a: V) -> i32 {
    return 5
}

@always_inline
pub fn <U> hot(a: U) -> i32 {
    return leaf(Wrap<U> { item: a }) + 2
}

pub fn <V> cleaf(a: V) eval -> i32 {
    return 7
}

pub fn <U> ct(a: U) eval -> i32 {
    return cleaf(Wrap<U> { item: a }) + 1
}

pub fn <V> dleaf(a: V) -> i32 {
    return 9
}

pub fn <U> ded(a: U) = dleaf(Wrap<U> { item: a }) + 1
