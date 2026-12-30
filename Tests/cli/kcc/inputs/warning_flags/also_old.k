ffi "c++" import "old.hh"

pub fn <T> twice(x: T) -> T {
    return old_one(old_one(x))
}
