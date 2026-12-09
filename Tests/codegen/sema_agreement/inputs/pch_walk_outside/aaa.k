// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: the first
// module by path, whose stream reaches gen.k through its bound; it carries
// nothing, the entry does.
import gen::*

pub fn <T impl Twice> first(const x: T) -> i32 { return x.twice() }
