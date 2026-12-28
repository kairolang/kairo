var made = 0

pub fn count() -> i32 {
    return made
}

pub struct R {
    pub var v: i32
    pub fn R(self) {
        made += 1
        self.v = 3
    }
}

pub struct Holder { pub var r: R }

pub class Base {
    pub var v: i32
    pub fn Base(self) {
        made += 1
        self.v = 3
    }
}

pub class Derived derives Base { pub var z: i32 = 1 }

@no_inline
pub fn plain() -> i32 {
    var r: R
    return r.v
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
