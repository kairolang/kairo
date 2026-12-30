import self::ext
import self::gen::hold
import self::mixin::K
import self::p::P

fn <X derives K<X>> lower(k: *K<X>) -> *X {
    return k as *X
}

pub fn same() -> i32 {
    var p = P()
    return lower<P>(&p)->p + hold<P>()
}
