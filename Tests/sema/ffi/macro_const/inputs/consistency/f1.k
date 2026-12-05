ffi "c" import "buf.h"

pub fn f1_ok() -> i32 {
    if BUF_SIZE! == sizeof buf_t {
        return 1
    }

    return 0
}
