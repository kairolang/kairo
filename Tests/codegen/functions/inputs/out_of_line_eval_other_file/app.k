import gauge::*
import gauge_impl::*

eval K: i32 = Gauge::sq(3)

fn main() -> i32 {
    return K + Gauge::sq(2)
}
