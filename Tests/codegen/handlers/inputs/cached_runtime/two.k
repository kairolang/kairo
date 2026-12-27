@no_inline
@export("two_at")
pub ffi "c" fn two_at(i: usize) -> i32 {
    var a: [i32; 2] = [3, 4]
    return a[i]
}
