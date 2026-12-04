import meter::*
import meter_impl::*

fn main() -> i32 {
    var m = Meter{v: 4}
    return m.conv<i32>(1)
}
