// common.h in both files, Fwd defined here: one definition each

ffi "c++" import "common.h"
ffi "c++" import "fwd_def.h"

import self::ok_other::from_other

fn main() -> i32 {
    var s: Shared
    var f: Fwd
    s.s = 2
    f.z = 1
    return s.s - f.z - from_other()
}
