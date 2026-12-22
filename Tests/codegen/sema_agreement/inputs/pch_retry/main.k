// The entry of Tests/codegen/sema_agreement/interface_pch_retry.k.
import util::*

ffi "c" fn pch_retry_main(x: i32) -> bool = x == x

fn main() -> i32 {
    var a = chosen(1)
    return if (pch_retry_main(a)) => (twice<i32>(1) + plain(0) - a) else => 2
}
