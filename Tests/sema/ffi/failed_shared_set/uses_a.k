// Corpus for the tests here: a module whose header list is good_a.h.
ffi "c" import "good_a.h"

pub fn fa() -> i32 {
    return a_val()
}
