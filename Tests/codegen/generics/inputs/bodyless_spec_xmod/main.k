// Corpus for codegen/generics/bodyless_spec_xmod.k: the program.
import prim::*
import spec::*
import user::*

fn main() -> i32 {
    var c = C()
    if pick<u8>() != 9 || c.m<i32>() != 6 {
        return 1
    }

    if via_user() != 96 {
        return 2
    }

    return 0
}
