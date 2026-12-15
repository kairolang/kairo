// main.k
import self::calc
import std::io::println

fn main() -> i32 {
    println(f"{calc::cxx_twice(21)}")
    return 0
}
