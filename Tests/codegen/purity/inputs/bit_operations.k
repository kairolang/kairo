@no_inline
pub fn low(x: u16) -> i32 {
    return __builtin_ctz(x) as i32
}

@no_inline
pub fn high(x: u64) -> i32 {
    return __builtin_clz(__builtin_bswap(x)) as i32
}

@no_inline
pub fn ones(x: u16) -> i32 {
    return __builtin_popcount(x) as i32
}

@no_inline
pub fn turned(x: u64) -> u64 {
    return __builtin_rotl(x, 8)
}
