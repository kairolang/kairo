import defs::*
import lib::{
    C,
    E1,
}

pub fn use_cast() -> i32 {
    var c      = C()
    var r: i64 = 0
    try {
        r = c as i64
    } catch e: E1 {
        return 1
    }

    return r as i32 + c.v
}
