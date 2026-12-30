pub fn twice(x: i32) -> i32 {
    var y = x as i32
    return y * 2
}

pub fn <T> once(x: T) -> T {
    eval if sizeof(T) == 1 {
        compile_warn!("a narrow type")
    }

    return x
}
