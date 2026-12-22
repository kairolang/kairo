// first.h defines the guard macro, so this parse of second.h skips the names
ffi "c" import "first.h"
ffi "c" import "second.h"

pub fn from_both() -> i32 {
    return shared_fn(only_first() + only_second())
}
