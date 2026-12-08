// main.k's second import. base is already initialized through zeta, so
// its walk adds only leaf, then alpha itself.
ffi "c" import "stdio.h"

import self::base
import self::leaf

fn note() -> i32 {
    printf("alpha base=%d leaf=%d\n", base::seen, leaf::seen)
    return 1
}

pub var seen: i32 = note()
