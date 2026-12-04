import gauge::*
import gauge_impl::*

fn main() -> i32 {
    var g = Gauge{v: 13}
    return g.twice()
}
