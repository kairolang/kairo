import self::mixin::K

pub fn <X derives K<X>> two(k: *K<X>) -> *X {
    return k as *X
}
