// second.h by itself, unqualified
eval if defined!(__CHAR_BIT__) {
    ffi "c" import "second.h"

    pub fn from_bare() -> i32 {
        var n: shared_int  = shared_fn(only_second())
        var p: shared_pair = shared_pair { a: 1, b: 2 }
        return n + p.a + shared_var + shared_ns::in_ns(4) + (SHARED_TWO as u32 as i32)
    }
}
