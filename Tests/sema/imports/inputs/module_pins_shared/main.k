import std::io
import clang::basic
import clang::basic::{Loc}
import clang::basic::from_b

fn main() -> i32 {
    var l = Loc()
    io::println(f"{basic::from_a() + from_b()} {l.line}")
    return 0
}
