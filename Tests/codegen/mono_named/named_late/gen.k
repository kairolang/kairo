pub fn <T> late(a: T) -> i32 {
    return 5
}

pub interface My {
    fn my(const self) -> i32
}

extend i32 impl My {
    inline fn my(const self) -> i32 {
        return late(self)
    }
}

pub fn <K impl My, T> inner(k: K, a: T) -> i32 {
    return k.my()
}

pub fn <T> outer(a: T) -> i32 {
    return late(a) + inner(1, a)
}
