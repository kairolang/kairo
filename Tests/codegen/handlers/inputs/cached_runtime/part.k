@no_inline
@export("part_at")
pub ffi "c" fn part_at(i: usize) -> i32 {
    var a: [i32; 2] = [5, 6]
    return a[i]
}
