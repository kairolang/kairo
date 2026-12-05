// Corpus for codegen/generics/bodyless_spec_xmod.k: uses that spec.k serves,
// in a module that does not import it.
import prim::*

pub fn via_user() -> i32 {
    var c = C()
    return pick<u8>() * 10 + c.m<i32>()
}
