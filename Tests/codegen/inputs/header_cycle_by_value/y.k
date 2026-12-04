// y.k: see x.k.
import self::x::*
import self::z::*

pub struct Y1 {
    pub var v: i32;
}

pub class Y2 {
    pub var z: Z1
    pub var n: i32

    pub fn Y2(self, n: i32) {
        self.n = n
        self.z.v = n
    }

    pub fn get(self) -> i32 {
        return self.z.v + self.n
    }
}
