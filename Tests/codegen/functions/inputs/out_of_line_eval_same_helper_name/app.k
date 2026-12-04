// A third priv bias() of the same signature.

import gauge::*
import gauge_impl::*

eval fn bias() -> i32 {
    return 1000
}

eval K: i32 = Gauge::sq(3)

fn main() -> i32 {
    return K + Gauge::sq(2) + Gauge::own() + bias() - 1000 // 10 + 5 + 100
}
