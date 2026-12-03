// Corpus for bad_header.k: a module whose header has an error.
ffi "c" import "bad.h"

pub fn fbad() -> i32 {
    return 0
}
