// A library with the only `@handler(crash)` of a program that links it with
// `-l`, and a function for each check that can fail.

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

@no_inline
@export("lib_at")
ffi "c" fn lib_at(i: usize) -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    return a[i]
}

@no_inline
@export("lib_check")
ffi "c" fn lib_check(i: usize) -> i32 {
    assert i < 3, f"value was {i}"
    return 0
}
