// Corpus for codegen/generics/bodyless_spec_xmod.k: the primaries, with no
// body of their own.
pub fn <T> pick() -> i32

pub class C {
    pub var v: i32 = 5
    pub fn <U> m(self) -> i32
}
