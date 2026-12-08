// main.k's first import, and the cycle's first file: cyc_a imports cyc_b,
// which imports cyc_a back.
ffi "c" import "stdio.h"

import self::cyc_b

fn note() -> i32 {
    printf("cyc_a b=%d\n", cyc_b::seen)
    return 1
}

pub var seen: i32 = note()
