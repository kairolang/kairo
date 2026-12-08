// main.k's first import: in source order its global runs first, but late.k's
// @init_priority(500) global and main.k's (450) run ahead of it.
ffi "c" import "stdio.h"

fn note() -> i32 {
    printf("early\n")
    return 1
}

pub var seen: i32 = note()
