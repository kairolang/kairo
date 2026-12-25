var ticks = 0

@pure
pub fn <T> same(x: i32) -> i32 {
    return x
}

pub fn <> same<i64>(x: i32) -> i32 {
    ticks += 1
    return x
}

pub fn count() -> i32 {
    return ticks
}
