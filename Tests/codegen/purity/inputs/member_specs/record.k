var ticks = 0

pub fn tick() {
    ticks += 1
}

pub fn count() -> i32 {
    return ticks
}

pub class <T> Box {
    pub var v: i32 = 0

    @pure
    pub fn plain(const self) -> i32 {
        return 1
    }

    @pure
    pub fn aliased(const self) -> i32 {
        return 1
    }

    @pure
    pub fn <U> open(const self) -> i32 {
        return 1
    }

    @pure
    pub fn <U> every(const self) -> i32 {
        return 1
    }

    @pure
    pub fn <U> one(const self) -> i32 {
        return 1
    }

    @pure
    pub fn untouched(const self) -> i32 {
        return 1
    }
}

pub type Bytes = Box<u8>
