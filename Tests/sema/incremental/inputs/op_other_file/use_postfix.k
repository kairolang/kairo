import defs::*
import lib::{
    C,
    E1,
}

pub fn use_postfix() -> i32 {
    var c = C()
    var r = 0
    try {
        c++
    } catch e: E1 {
        return 1
    }

    return r + c.v
}
