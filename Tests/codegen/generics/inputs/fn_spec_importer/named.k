// Corpus for codegen/generics/fn_spec_beside_call.k: the primary imported by name.
import lib::kind

fn <> kind<string>(const x: string) -> i32 {
    return 6
}

fn main() -> i32 {
    var s = "a"
    if kind(s) != 6 || kind(2) != 4 {
        return 1
    }

    return 0
}
