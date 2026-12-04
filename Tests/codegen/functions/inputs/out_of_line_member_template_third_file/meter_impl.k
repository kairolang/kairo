// Defines Meter::conv; its body names times() (from scale.k, which meter.k
// and app.k do not import) and bias(), this file's own priv helper.

import meter::*
import scale::*

fn bias() -> i32 {
    return 2
}

fn <U> Meter::conv(const self, u: U) -> i32 {
    return times(self.v, 2) + bias()
}
