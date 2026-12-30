ffi "c" fn one_at(i: usize) -> i32

fn main() -> i32 {
    var a: [i32; 2] = [0, 1]
    return unsafe (one_at(1)) - a[1] - 1
}
