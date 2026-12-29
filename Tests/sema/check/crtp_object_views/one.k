import self::mixin::K

pub fn <X derives K<X>> one(k: *K<X>) -> *X {
    return k as *X
}
