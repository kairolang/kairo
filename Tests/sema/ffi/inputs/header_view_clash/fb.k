// b.h alone parses.
ffi "c" import "b.h"

pub fn gb() -> i32 {
    return b_val()
}
