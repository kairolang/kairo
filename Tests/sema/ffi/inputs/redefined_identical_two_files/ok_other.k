// common.h in both files, Fwd only declared here

ffi "c++" import "common.h"
ffi "c++" import "fwd.h"

pub fn from_other() -> i32 {
    var s: Shared
    s.s = 1
    return s.s
}
