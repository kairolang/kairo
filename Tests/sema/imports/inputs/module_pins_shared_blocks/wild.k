import std::io
import pack::inner::*

fn main() -> i32 {
    io::println(f"{f()} {g()} {both(3)} {both(1.5)}")
    return 0
}
