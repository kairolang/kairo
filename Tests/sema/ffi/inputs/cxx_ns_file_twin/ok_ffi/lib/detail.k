ffi "c++" import "x.h"

pub ffi "c++" fn twice(const it: lib::Item) -> i32 {
    return it.v * 2
}
