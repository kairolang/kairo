ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf("fault handler: %d\n", signal)
        fflush(&null)
        _Exit(4)
    }
}

pub fn own_at(i: usize) -> i32 {
    var a: [i32; 2] = [7, 8]
    return a[i]
}
