// Compiled on its own by main.k: the program's `@handler(crash)`.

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
