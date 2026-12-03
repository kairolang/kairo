// Corpus for the tests here: a module whose header list is good_b.h.
ffi "c" import "good_b.h"

pub fn fb() -> i32 {
    return b_val()
}
