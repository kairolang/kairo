// A guarded import: this list keeps its own parse in the shared header set.
ffi "c" import "wide.h"

eval if defined!(WIDE) {
    ffi "c" import "shape.h"
    pub fn g4() -> i32 {
        return 4
    }
} else {
    pub fn g4() -> i32 {
        return 0
    }
}
