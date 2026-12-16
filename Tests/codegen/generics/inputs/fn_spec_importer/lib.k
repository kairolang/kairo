// Corpus for codegen/generics/fn_spec_beside_call.k: the primaries.
pub fn <U> kind(const x: U) -> i32 {
    return 4
}

pub fn <T> width() -> i32 {
    return 0
}

pub fn kind(a: i32, b: i32) -> i32 {
    return a + b
}

pub fn kind_of_string() -> i32 {
    var s = "a"
    return kind(s)
}
