pub interface Named {
    fn name(self) -> i32
}

pub interface Go {
    fn go(self) -> i32
}

pub interface Holder {
    type Item
    fn size(self) -> i32
}

pub interface Names {
    type Item impl Named
    fn size(self) -> i32
}

pub class R {
    pub var a: i32 = 1
}

pub class B {
    pub fn name(self) -> i32 {
        return 7
    }
}

pub class D derives pub B {
}

pub class X {
    pub fn size(self) -> i32 {
        return 1
    }
}

pub class Y {
    pub type Item = R

    pub fn size(self) -> i32 {
        return 1
    }
}

pub class C {
    pub fn <U> m(self) -> i32
}

pub class <T> Box {
    pub fn go(self) -> i32 requires T impl Named {
        return 1
    }
}

pub fn <T impl Named> name_of(v: T) -> i32 {
    return v.name()
}

pub fn <T impl Go> run(v: T) -> i32 {
    return v.go()
}

pub fn <T impl Holder> held(v: T) -> i32 {
    return v.size()
}

pub fn <T impl Names> names(v: T) -> i32 {
    return v.size()
}

pub fn <T impl Eq> same(a: *const T, b: *const T) -> bool {
    return *a == *b
}
