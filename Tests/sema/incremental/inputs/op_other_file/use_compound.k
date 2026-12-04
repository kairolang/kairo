import defs::*
import lib::{
    C,
    E1,
}

pub fn use_compound() -> i32 {
    var c = C()
    var r = 0
    try {
        c *= 2
    } catch e: E1 {
        return 1
    }

    return r + c.v
}
