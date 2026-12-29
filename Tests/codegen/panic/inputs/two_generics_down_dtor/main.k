import gen
import std::io
import ua
import ub

fn main() -> i32 {
    var a = ua::use_a()
    io::println(f"a: {a} made {gen::made} once {gen::each_ended_once()}")
    var b = ub::use_b()
    io::println(f"b: {b} made {gen::made} once {gen::each_ended_once()}")
    return 0
}
