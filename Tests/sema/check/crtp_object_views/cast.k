import self::far
import self::mixin::K
import self::p::P

pub fn <X derives K<X>> down(k: *K<X>) -> *X {
    return k as *X
}

pub fn five() -> i32 {
    var p = P()
    return down<P>(&p)->p + far::far()
}
