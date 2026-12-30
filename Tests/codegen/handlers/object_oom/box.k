// Included by main.k's C++ part: the instance allocates there.

pub fn <T> boxed(x: T) -> T {
    var *p  = @create T(x)
    var out = *p
    @destroy p
    return out
}
