// A body in the file that declares the member, instantiated from another.
pub class Fin {
    priv var f_: i32 = 3
    pub fn Fin(self) { }
}

pub fn <T: type> peek(x: *T) -> i32 {
    return x->f_
}
