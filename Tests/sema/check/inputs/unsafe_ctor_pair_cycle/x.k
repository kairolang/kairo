// Builds y.k's Box with each constructor; y.k imports this file back.
import std::io::println
import y::*

pub fn base() -> i32 {
    return 1000
}

fn main() -> i32 {
    var a = Box(1)
    var b = unsafe Box(2)
    var c = made()
    println(f"{a.v} {b.v} {c.v}")
    return a.v + b.v + c.v - 206
}
