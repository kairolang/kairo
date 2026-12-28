ffi "c" import "wchar.h"

pub inline fn one() -> i32 {
    // no cast: wint_t is signed on some hosts
    return if btowc(1) == 1 => 1 else => 0
}
