pub interface Holder {
    type Item
    fn size(self) -> i32
}

pub class X {
    pub fn size(self) -> i32 {
        return 1
    }
}

pub fn <T impl Holder> size_of(v: T) -> i32 {
    return v.size()
}

pub fn <T impl Holder> twice(v: T) -> i32 {
    return v.size() * 2
}
