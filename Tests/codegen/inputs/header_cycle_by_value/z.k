// z.k: see x.k.
import self::x::*
import self::y::*

pub struct Z1 {
    pub var v: i32;
}

pub struct Z2 {
    pub var x: X2;
}

pub enum Pick {
    Two { y: Y2 },
    Neither,
}
