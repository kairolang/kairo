ffi "c" import "stdio.h"

pub inline fn one() -> i32 {
    return if (puts("called") >= 0) => 1 else => 0
}
