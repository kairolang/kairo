// Corpus for guarded_list.k: a module whose header list has a guarded header.
ffi "c" import "good_g.h"

eval if defined!(FSS_GUARD) {
    ffi "c" import "guarded.h"
    pub fn fguard() -> i32 {
        return guarded_val() + g_val()
    }
} else {
    pub fn fguard() -> i32 {
        return 0
    }
}
