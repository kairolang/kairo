// top.k with the imports the other way round: the program's own build does
// not depend on import order.
import self::z::*
import self::y::*
import self::x::*

fn main() -> i32 {
    var a: X1
    a.y.v = 1
    var z: Z2
    z.x.v = 2
    var y = Y2(3)
    return x_sum(a, z) + y.get()
}
