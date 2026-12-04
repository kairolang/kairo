// Defines Gauge::sq; its body calls this file's bias(), not gauge.k's or
// app.k's.

import gauge::*

eval fn bias() -> i32 {
    return 1
}

eval static fn Gauge::sq(v: i32) -> i32 {
    return v * v + bias()
}
