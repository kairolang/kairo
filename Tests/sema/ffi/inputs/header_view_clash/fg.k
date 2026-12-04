// A guarded import: this list keeps its own parse in the shared header set.
ffi "c" import "g.h"

eval if defined!(HVC_GUARD) {
    ffi "c" import "b.h"
    pub fn gg() -> i32 {
        return b_val()
    }
} else {
    pub fn gg() -> i32 {
        return 0
    }
}
