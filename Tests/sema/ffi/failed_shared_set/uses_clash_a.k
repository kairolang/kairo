// Corpus for macro_clash.k: its header defines the macro TAKEN.
ffi "c" import "clash_a.h"

pub fn fclash_a() -> i32 {
    return clash_a_val()
}
