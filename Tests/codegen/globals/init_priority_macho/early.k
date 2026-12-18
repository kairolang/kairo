// main.k's first import: a global without a priority.
ffi "c" import "stdio.h"

fn note() -> i32 {
    printf("early\n")
    return 1
}

pub var seen: i32 = note()
