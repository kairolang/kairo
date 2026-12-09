// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: holds aaa but
// does not reach gen.k itself.
import aaa::*
import bbb::*

fn main() -> i32 {
    return plain(0)
}
