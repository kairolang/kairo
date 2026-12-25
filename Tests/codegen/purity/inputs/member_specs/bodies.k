import self::record::*

extend Box<u8> {
    pub fn plain(const self) -> i32 {
        tick()
        return 2
    }

    pub fn <U> open(const self) -> i32 {
        tick()
        return 2
    }

    pub fn <> one<i32>(const self) -> i32 {
        tick()
        return 2
    }

    pub fn op -(const self, b: i32) -> i32 {
        return b
    }
}

extend Bytes {
    pub fn aliased(const self) -> i32 {
        tick()
        return 2
    }
}

extend <T> Box<T> {
    pub fn <> every<i32>(const self) -> i32 {
        tick()
        return 2
    }
}
