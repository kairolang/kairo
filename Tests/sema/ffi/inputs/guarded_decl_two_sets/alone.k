// second.h by itself, named: every name it declares is a member of `c`
eval if defined!(__CHAR_BIT__) {
    ffi "c++" import "second.h" as c

    pub fn from_alone() -> i32 {
        var n: c::shared_int      = c::shared_fn(c::only_second())
        var p: c::shared_pair     = c::shared_pair { a: 1, b: 2 }
        var q: *c::shared_opaque? = null
        var b: c::shared_box<i32> = c::shared_box<i32> { v: 3 }
        if q != null || c::SHARED_TWO as u32 != 2 || c::shared_enum::SHARED_ONE as u32 != 1 {
            return 100
        }

        return n + p.a + c::shared_var + c::shared_ns::in_ns(4) + b.v
    }
}
