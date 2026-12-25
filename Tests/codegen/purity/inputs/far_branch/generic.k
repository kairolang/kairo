var ticks = 0

pub fn tick() {
    ticks += 1
}

pub fn count() -> i32 {
    return ticks
}

@pure
pub fn <T> at_file(x: i32) -> i32 {
    return x
}

@pure
pub fn <T> in_else(x: i32) -> i32 {
    return x
}

pub class <T> Box {
    pub var v: i32 = 0

    @pure
    pub fn in_extension(const self) -> i32 {
        return 1
    }

    @pure
    pub fn extended(const self) -> i32 {
        return 1
    }
}
