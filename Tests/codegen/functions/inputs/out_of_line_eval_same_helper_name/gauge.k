// The class, with a priv helper of the same name and signature as the one
// in gauge_impl.k.

pub class Gauge {
    pub var v: i32

    pub eval static fn sq(v: i32) -> i32
    pub fn own() -> i32
}

eval fn bias() -> i32 {
    return 100
}

fn Gauge::own() -> i32 {
    return bias()
}
