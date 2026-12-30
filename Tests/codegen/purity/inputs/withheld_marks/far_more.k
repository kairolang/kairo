// Member specializations written as an extension at the arguments.
import self::far_lib::*

eval if true {
    @pure
    pub fn <> pick<bool>(x: i32) -> i32 {
        return x + 2
    }
}

extend Shape<u8> {
    pub fn size(const self) -> i32 {
        return 3
    }

    pub static fn twice(x: i32) -> i32 {
        return x + x
    }

    pub fn <U> sides(const self) -> i32 {
        return 3
    }
}
