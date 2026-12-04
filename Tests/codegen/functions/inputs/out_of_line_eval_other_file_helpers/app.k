import meter::*
import meter_impl::*

eval K: i32 = Meter::scaled(2)

fn main() -> i32 {
    var m = Meter{v: Meter::offset()}
    return K + m.v + Meter::scaled(1)
}
