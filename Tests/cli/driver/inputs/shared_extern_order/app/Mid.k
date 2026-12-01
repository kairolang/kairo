// Tests/cli/driver/incremental_shared_extern_order.k: in both graphs, homes
// neither instance in either, and lists both `extern`.
import Gen::Box
import Low::low_n

pub fn mid_n() -> i32 {
    var b = Box<i32>(4)
    var c = Box<u8>(2 as u8)
    return b.get() + (c.get() as i32) + low_n()
}
