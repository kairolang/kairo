pub struct <E> Wrap {
    pub var item: E
}

pub fn <V> hot_leaf(a: V) -> i32 {
    return 1
}

@always_inline
pub fn <U> hot(a: U) -> i32 {
    return hot_leaf(Wrap<U> { item: a })
}

pub fn <V> duck_leaf(a: V) -> i32 {
    return 2
}

pub class <U: type> Duck {
    pub var v: U
    pub fn Duck(self, v: U) {
        self.v = v
    }

    pub fn get(self) -> i32 {
        return duck_leaf(Wrap<U> { item: self.v })
    }
}

pub fn <V> sized_leaf(a: V) -> i32 {
    return 4
}

pub class <U, eval N: usize> Sized {
    pub var v: [U; N]
    pub fn Sized(self) { }

    pub fn get(self, a: U) -> i32 {
        return sized_leaf(Wrap<U> { item: a })
    }
}

/// Reaches the three first, so each is met inside a reach before it is named
pub fn <T> all(a: T) -> i32 {
    var d = Duck<T>(a)
    var s = Sized<T, sizeof string>()
    return hot(a) + d.get() + s.get(a)
}
