import self::mixin::K

pub class Q derives K<Q> { pub var q: i32 = 11 }

pub fn read() -> i32 {
    var k = K<Q>()
    return k.h
}
