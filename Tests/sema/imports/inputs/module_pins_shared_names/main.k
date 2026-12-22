import names::*
import std::io

fn main() -> i32 {
    var one: i32 = 1
    io::println(f"{local_a()} {local_b()}")
    io::println(f"{pick(one)} {pick(1.0)}")
    io::println(f"{one.a_up()} {one.b_up()}")
    return 0
}
