@no_inline
@export("one_at")
pub ffi "c" fn one_at(i: usize) -> i32 {
    var a: [i32; 2] = [1, 2]
    return a[i]
}
