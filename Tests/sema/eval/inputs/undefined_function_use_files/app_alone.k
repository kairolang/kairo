// gauge_impl.k is not part of this program: nothing defines sq or conv.
import gauge::*

fn main() -> i32 {
    var g = Gauge { v: 4 }
    return probe(g)
}
