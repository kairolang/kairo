// Corpus for macro_clash.k: its header declares a function named TAKEN.
ffi "c" import "clash_b.h"

pub fn fclash_b() -> i32 {
    return TAKEN()
}
