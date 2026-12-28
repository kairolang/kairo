pub type Quiet = @unwind(never) unsafe fn(i32) -> i32

pub fn plain(x: i32) -> i32 {
    return 2 * x
}

@unwind(never)
pub fn kept(x: i32) -> i32 {
    return 3 * x
}

pub fn first() -> Quiet {
    return plain
}
