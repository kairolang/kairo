import defs::*
import lib::{
    C,
    E1,
}

pub fn use_subscript() -> i32 {
    var c = C()
    var r = 0
    try {
        r = c[1]
    } catch e: E1 {
        return 1
    }

    return r + c.v
}
