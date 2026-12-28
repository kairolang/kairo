ffi "c++" import "shared.h"

pub fn use_as_cxx(f: unsafe fn(i32) -> i32) -> i32 {
    return shared_apply(f, 3)
}

pub fn keep_as_cxx(f: shared_cb) -> shared_cb {
    return f
}
