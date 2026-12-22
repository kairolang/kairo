import std::io
import pack::inner::*

fn main() -> i32 {
    io::println(f"{f()} {g()} {both(3 as i32)} {both(1.5)}")
    return 0
}
