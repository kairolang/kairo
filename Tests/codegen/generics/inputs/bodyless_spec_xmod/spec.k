// Corpus for codegen/generics/bodyless_spec_xmod.k: the specializations, in
// a module of their own.
import prim::*

fn <> pick<u8>() -> i32 {
    return 9
}

extend C {
    pub fn <> m<i32>(self) -> i32 {
        return self.v + 1
    }
}
