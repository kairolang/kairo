import self::record::*

@no_inline
pub fn plain(const b: *Box<u8>) -> i32 {
    return b->plain()
}

@no_inline
pub fn aliased(const b: *Box<u8>) -> i32 {
    return b->aliased()
}

@no_inline
pub fn open(const b: *Box<u8>) -> i32 {
    return b->open<u16>()
}

@no_inline
pub fn every(const b: *Box<u8>) -> i32 {
    return b->every<i32>()
}

@no_inline
pub fn one(const b: *Box<u8>) -> i32 {
    return b->one<i32>()
}

@no_inline
pub fn untouched(const b: *Box<u8>) -> i32 {
    return b->untouched()
}
