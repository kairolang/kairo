// Imported by main.k through module handles.

pub var v: i32 = 4

pub fn plain() -> i32 {
    return 0
}

pub fn <T> g() -> i32 {
    return 1
}

pub module inner {
    pub fn <T> f() -> i32 {
        return 2
    }
}

pub class Box {
    pub static fn <T> make() -> i32 {
        return 3
    }
}
