// i1.h and c1.h here, i2.h and c2.h in its importer: two definitions of one
// program's entities

ffi "c++" import "i1.h"
ffi "c" import "c1.h"

pub fn from_i1() -> i32 {
    var b: Base
    b.a = twice(1)
    return b.a
}
