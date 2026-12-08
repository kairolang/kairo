// main.k's second import, outside the cycle.
ffi "c" import "stdio.h"

fn note() -> i32 {
    printf("solo\n")
    return 1
}

pub var seen: i32 = note()
