import gauge::*

eval static fn Gauge::sq(v: i32) -> i32 {
    return v * v
}

fn <U> Gauge::conv(const self, u: U) -> i32 {
    return self.v + 1
}
