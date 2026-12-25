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

@pure
@no_inline
pub fn written() -> i32 {
    var r: R
    return r.v
}

@pure
@no_inline
pub fn in_a_field() -> i32 {
    var h: Holder
    return h.r.v
}

@pure
@no_inline
pub fn in_an_array() -> i32 {
    var r: [R; 2]
    return r[1].v
}

@pure
@no_inline
pub fn in_a_tuple() -> i32 {
    var t: (R, i32)
    return t.0.v
}

@pure
@no_inline
pub fn in_a_base() -> i32 {
    var d: Derived
    return d.z
}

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
