// The entry of Tests/codegen/sema_agreement/macro_sibling_import.k.
import lib::pick
import std::io::println

fn main() -> i32 {
    var s = "s"
    println(f"{pick(s)} {pick(2)} {pick(true)}")
    return 0
}
