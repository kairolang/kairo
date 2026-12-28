// The constants of main.k.

pub eval  HALF:  f32 = 0.5
pub const FIXED: f32 = 0.5

pub struct Unit {
    pub eval         PART:  f32 = 0.5
    pub static const HELD:  f32 = 0.5
    pub static const COUNT: i32 = 6
    pub static const NEXT:  i32 = COUNT_OF_ALL + 1

    pub struct Inner {
        pub static const COUNT: i32 = 6
    }
}

pub struct <T> Shared {
    pub static const COUNT: i32 = 6
}

pub class Counted {
    pub static const COUNT: i32 = 6
}

pub const COUNT_OF_ALL: i32 = 5
pub const COUNT_AFTER       = COUNT_OF_ALL + 1
