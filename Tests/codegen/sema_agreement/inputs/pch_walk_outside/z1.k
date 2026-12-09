// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: reaches gen.k
// too.
import aaa::*
import bbb::*
import gen::*

struct P {
    var v: i32 = 2
}

extend P impl Twice {
    fn twice(const self) -> i32 { return self.v * 2 }
}

fn main() -> i32 {
    var p = P()
    return first(p) + plain(0)
}
