// A shared library with a crash handler, a check of its own and one it gives a
// C++ host as a template.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("handler: %.*s\n", len as i32, msg as unsafe *const u8)
        fflush(&null)
        _Exit(7)
    }
}

pub fn <T> at(x: T, i: usize) -> T {
    var a: [T; 4] = [x, x, x, x]
    return a[i]
}

@no_inline
@export("shared_at")
pub ffi "c" fn shared_at(i: usize) -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    return a[i]
}
