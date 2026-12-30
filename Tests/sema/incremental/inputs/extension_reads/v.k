import lib::*
import w::*

pub fn v() -> i32 {
    const t = (R(), 1)
    var n = if same(&t, &t) => 1 else => 0
    return n + run(Box<R>()) + held(X()) + names(Y()) + name_of(D())
}
