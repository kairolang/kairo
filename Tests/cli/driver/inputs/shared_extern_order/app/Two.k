// The second entry of Tests/cli/driver/incremental_shared_extern_order.k:
// Aaa.k moves Box<i32>'s home, Box<u8>'s stays in Low.k.
import Aaa::aaa_n
import Mid::mid_n

fn main() -> i32 {
    return mid_n() + aaa_n()
}
