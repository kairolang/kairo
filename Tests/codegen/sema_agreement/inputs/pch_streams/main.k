import large::large
import small::small
import std::io::println

fn main() -> i32 {
    println(f"{small("12")} {small("300")}")
    println(f"{large("300")} {large("x")}")
    return 0
}
