// x.k, y.k and z.k import each other, so their headers sit in one include
// cycle, and each holds a record of the next by value: X1 a Y1, Y2 a Z1,
// Z2 an X2. Whichever header a C++ file enters first, the other two are
// written while it is still open.
import self::y::*
import self::z::*

pub struct X1 {
    pub var y: Y1;
}

pub struct X2 {
    pub var v: i32;
}

pub fn x_sum(a: X1, z: Z2) -> i32 {
    return a.y.v + z.x.v
}
