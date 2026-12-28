// The program's handler decides what every header of the run says.
import cell

ffi "c" {
    fn host() -> i32
}

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> bool {
    return false
}

fn main() -> i32 {
    return host() + cell::pushed(5)
}
