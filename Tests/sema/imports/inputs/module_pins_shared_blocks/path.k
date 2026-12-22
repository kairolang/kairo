import std::io
import pack::inner::f
import pack::inner::g
import pack::inner::g as gg
import pack::inner::both
import pack::inner::deep::high
import pack::only_b::h

fn main() -> i32 {
    io::println(f"{f()} {g()} {gg()} {both(3 as i32)} {both(1.5)} {high()} {h()}")
    return 0
}
