// Corpus for missing_header.k: a module whose header does not exist.
ffi "c" import "no_such_header.h"

pub fn fmissing() -> i32 {
    return 0
}
