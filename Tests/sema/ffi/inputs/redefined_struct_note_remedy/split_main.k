// h1.h through split_h1.k, h2.h here: the two `Base` are still one program's

ffi "c++" import "h2.h"

import self::split_h1::from_h1

fn main() -> i32 {
    return from_h1()
}
