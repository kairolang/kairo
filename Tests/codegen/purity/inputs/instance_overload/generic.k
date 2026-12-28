@pure
pub fn <T> shape(const p: T) -> i32 {
    return 1
}

@no_inline
@pure
pub fn <T> through(const p: T) -> i32 {
    return shape(p)
}
