import defs::*
import lib::{
    C,
    E1,
}

pub fn use_contains() -> i32 {
    var c = C()
    var r = 0
    try {
        if 1 in c {
            r = 2
        }
    } catch e: E1 {
        return 1
    }

    return r + c.v
}
