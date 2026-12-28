import left
import right
import std::io::println

fn main() -> i32 {
    println(left::one().text())
    println(right::two().quoted())
    println(f"{right::boxes()}")
    return 0
}
