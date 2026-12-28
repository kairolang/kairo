ffi "c++" import "width.h"

pub ffi "c" fn over_width() -> i32 {
    return width(3 as u64)
}
