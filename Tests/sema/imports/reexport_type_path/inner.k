// Re-exported by mid.k (`pub import inner::*`) and mid_named.k
// (`pub import inner::{Box}`).

pub class Box {
    pub var v: i32 = 0
}

pub type Num = i32

pub fn make(v: i32) -> Box {
    var b = Box{}
    b.v = v
    return b
}
