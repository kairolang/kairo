pub fn <T> boxed(x: T) -> T {
    var *p  = @create T(x)
    var out = *p
    @destroy p
    return out
}

pub fn pushed(n: i32) -> i32 {
    var a: [i32] = [1, 2]
    a.push(n)
    return a[2]
}
