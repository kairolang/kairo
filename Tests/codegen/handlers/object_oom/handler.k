// Compiled on its own by main.k: the program's `@handler(oom)`.

ffi "c" import "stdio.h"

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> bool {
    unsafe {
        printf("oom handler\n")
        fflush(&null)
    }

    return true
}
