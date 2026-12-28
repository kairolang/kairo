import self::far_lib::*
import self::far_more::*
import self::far_user::*

fn main() -> i32 {
    var s = Shape<u8>()
    return far_size(&s) + far_twice(1) + far_sides(&s) + far_pick(1) - 11
}
