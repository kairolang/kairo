// i2.h and c2.h here, i1.h and c1.h through other.k

ffi "c++" import "i2.h"
ffi "c" import "c2.h"

import self::other::from_i1

fn main() -> i32 {
    var b: Base
    b.a = twice(2)
    return b.a - from_i1() - 2
}
