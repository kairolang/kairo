ffi "c" import "wchar.h"

pub inline fn one() -> i32 {
    return btowc(1) as i32
}
