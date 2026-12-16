// Corpus for codegen/generics/fn_spec_beside_call.k: the calls stand beside the
// specializations.
import lib::*

fn <> kind<string>(const x: string) -> i32 {
    return 6
}

fn <> width<u8>() -> i32 {
    return 8
}

class User {
    fn User(self) { }
    fn run(const self) -> i32 {
        var s = "a"
        return kind(s)
    }
}

fn main() -> i32 {
    var s = "a"
    if kind(s) != 6 || kind<string>(s) != 6 || kind(2) != 4 || kind(1, 2) != 3 {
        return 1
    }

    if width<u8>() != 8 || width<u16>() != 0 {
        return 2
    }

    if User().run() != 6 || kind_of_string() != 6 {
        return 3
    }

    var f: fn() -> i32 = width<u8>
    if f() != 8 {
        return 4
    }

    return 0
}
