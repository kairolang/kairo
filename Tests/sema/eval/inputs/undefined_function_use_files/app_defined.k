import gauge::*
import gauge_impl::*

eval K: i32 = Gauge::sq(3)

fn main() -> i32 {
    var g = Gauge { v: 4 }
    return K + g.conv(1) + probe(g)
}
