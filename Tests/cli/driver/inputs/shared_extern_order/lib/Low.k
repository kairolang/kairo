// Tests/cli/driver/incremental_shared_extern_order.k: the lower root's user
// of both instances, their home in One.k's graph.
import Gen::Box

pub fn low_n() -> i32 {
    var b = Box<i32>(3)
    var c = Box<u8>(1 as u8)
    return b.get() + (c.get() as i32)
}
