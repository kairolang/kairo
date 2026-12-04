// Defines Pt's eval members; their bodies name twice() (from twice.k, which
// pt.k and app.k do not import) and bias(), this file's own priv helper.

import pt::*
import twice::*

eval fn bias() -> i32 {
    return 1
}

eval static fn Pt::sq(v: i32) -> i32 {
    return v * v + bias()
}

eval fn Pt::scaled(const self) -> i32 {
    return twice(self.x)
}

eval fn Pt::op + (const self, o: Pt) -> Pt {
    return Pt(twice(self.x) + o.x + bias())
}
