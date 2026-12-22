module guarded

pub fn sign(x: i32) -> i32 where x < 0 {
    return -1
}

pub fn sign(x: i32) -> i32 {
    return 0
}
