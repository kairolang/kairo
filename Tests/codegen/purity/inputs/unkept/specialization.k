var made = 0

pub fn count() -> i32 {
    return made
}

@pure
pub fn <T> pick(x: i32) -> i32 {
    return x
}

pub fn <> pick<i64>(x: i32) -> i32 {
    made += 1
    return x
}

@no_inline
pub fn plain() -> i32 {
    return pick<i64>(1)
}
