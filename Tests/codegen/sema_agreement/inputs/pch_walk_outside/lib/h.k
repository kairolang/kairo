// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: the library
// half, without std::iter.
import std::io

fn main() -> i32 {
    io::println("hello")
    return 0
}
