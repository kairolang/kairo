pub var level = 1

pub fn raise() {
    level += 1
}

@pure
@no_inline
pub fn written() -> i32 {
    static s: i32 = level
    return s
}

@no_inline
pub fn plain() -> i32 {
    static s: i32 = level
    return s
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
