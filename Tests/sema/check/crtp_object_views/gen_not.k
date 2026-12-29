import self::mixin::K

pub interface Named {
    fn name(const self) -> i32
}

pub fn <T derives K<T>> hold() -> i32 {
    eval if !(T impl Named) {
        var k = K<T>()
        return k.h
    }

    return 0
}
