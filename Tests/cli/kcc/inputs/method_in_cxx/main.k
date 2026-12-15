// main.k
import std::io::println
import self::w::Widget

fn main() -> i32 {
    var x = Widget(4)
    x.add(3)
    println(f"{x.twice()} {x.n}")
    return 0
}
