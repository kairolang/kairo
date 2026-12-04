import gauge::*
import twice::*

eval static fn Gauge::sq(v: i32) -> i32 {
    return twice(v) * v
}
