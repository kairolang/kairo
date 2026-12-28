import self::generic

@no_inline
pub fn at_file(x: i32) -> i32 {
    return generic::at_file<i64>(x)
}

@no_inline
pub fn in_else(x: i32) -> i32 {
    return generic::in_else<i64>(x)
}

@no_inline
pub fn in_extension(const b: *generic::Box<u8>) -> i32 {
    return b->in_extension()
}

@no_inline
pub fn extended(const b: *generic::Box<u8>) -> i32 {
    return b->extended()
}
