// The first TU in the main root to use `*Foo?`, the instance ast::Node only
// named: one TU of this root has to define it.

import ast::Node::*

pub fn try_it(n: i32, fin: *Foo?) -> i32 {
    if fin == &null {
        return n
    }

    return n + unwrap!(fin)->x
}
