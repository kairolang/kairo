import shared

fn main() -> i32 {
    var x = 1
    unsafe {
        x = 2
    }

    return shared::shared(&x)
}
