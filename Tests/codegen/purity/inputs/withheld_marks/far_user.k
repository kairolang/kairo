// Does not import far_more.k: what these calls run is not in sight here.
import self::far_lib::*

@pure
pub fn far_size(const b: *Shape<u8>) -> i32 {
    return b->size()
}

@pure
pub fn far_pick(x: i32) -> i32 {
    return pick<bool>(x)
}

@pure
pub fn far_twice(x: i32) -> i32 {
    return Shape<u8>::twice(x)
}

@pure
pub fn far_sides(const b: *Shape<u8>) -> i32 {
    return b->sides<u16>()
}
