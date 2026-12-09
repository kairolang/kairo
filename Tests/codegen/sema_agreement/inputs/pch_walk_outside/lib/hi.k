// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: the library
// half, with std::iter, whose stream reaches builtin::base::ops (no object).
import std::io
import std::iter

fn main() -> i32 {
    io::println("hello")
    return 0
}
