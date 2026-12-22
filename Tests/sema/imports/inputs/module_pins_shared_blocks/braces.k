import std::io
import pack::inner::{f as ff, g, both, deep::low, deep::high}

fn main() -> i32 {
    io::println(f"{ff()} {g()} {both(3 as i32)} {both(1.5)} {low()} {high()}")
    return 0
}
