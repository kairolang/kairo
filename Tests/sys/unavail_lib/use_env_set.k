// env::set on a target that has no such function.

import sys::env
import sys::error::*
import sys::os_str::*

fn set_it() unsafe panic(SpawnError!) {
    env::set(OsStr::of("SYS_UNAVAIL"), OsStr::of("1"))
}

fn main() -> i32 {
    return 0
}
