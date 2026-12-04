import defs::*
import lib::{
    C,
    E1,
}

pub fn use_unary() -> i32 {
    var c = C()
    var r = 0
    try {
        r = -c
    } catch e: E1 {
        return 1
    }

    return r + c.v
}
