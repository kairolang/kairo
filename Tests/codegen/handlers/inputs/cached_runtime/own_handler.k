ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("own handler: %.*s\n", len as i32, msg as unsafe *const u8)
        fflush(&null)
        _Exit(5)
    }
}

pub fn own_at(i: usize) -> i32 {
    var a: [i32; 2] = [7, 8]
    return a[i]
}
