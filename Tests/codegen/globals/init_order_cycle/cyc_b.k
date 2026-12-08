// Closes the cycle: its import of cyc_a leads back into a file whose
// imports are still being walked, so the walk skips it and cyc_b's
// globals run before cyc_a's.
ffi "c" import "stdio.h"

import self::cyc_a

fn note() -> i32 {
    printf("cyc_b a=%d\n", cyc_a::seen)
    return 1
}

pub var seen: i32 = note()
