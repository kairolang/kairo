import lib::*
import late::*

pub fn k() -> i32 {
    const t = (R(), 1)
    var c = C()
    var n = if same(&t, &t) => 1 else => 0
    return n + run(Box<R>()) + held(X()) + names(Y()) + name_of(D()) + c.m<i32>()
}
