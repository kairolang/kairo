// a.h alone parses.
ffi "c" import "a.h"

pub fn ga() -> i32 {
    return a_val()
}
