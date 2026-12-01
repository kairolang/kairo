// Tests/cli/driver/incremental_shared_extern_order.k: only in Two.k's graph,
// where it asks for Box<i32> first and so takes its home out of Low.k.
import Gen::Box

pub fn aaa_n() -> i32 {
    var b = Box<i32>(5)
    return b.get()
}
