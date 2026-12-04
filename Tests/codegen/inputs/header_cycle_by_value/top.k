// The entry: reaches the cycle's three headers.
import self::x::*
import self::y::*
import self::z::*

fn main() -> i32 {
    var a: X1
    a.y.v = 1
    var z: Z2
    z.x.v = 2
    var y = Y2(3)
    return x_sum(a, z) + y.get()
}
