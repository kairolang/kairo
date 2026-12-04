// Defines Meter's eval members; their bodies name times() (from scale.k,
// which meter.k does not import) and bias(), this file's own priv helper.

import meter::*
import scale::*

eval fn bias() -> i32 {
    return 3
}

eval static fn Meter::scaled(v: i32) -> i32 {
    return times(v, 4) + bias()
}

eval static fn Meter::offset() -> i32 {
    return Meter::scaled(1) - 7
}
