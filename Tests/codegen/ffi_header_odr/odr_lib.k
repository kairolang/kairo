ffi "c++" import "odr.hpp"

pub fn odr_sum(a: i32, b: i32) -> i32 {
    return odr_add(a, b)
}

pub inline fn odr_from_base(a: i32) -> i32 {
    return odr_add(odr_base, a)
}
